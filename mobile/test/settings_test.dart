import 'dart:async';

import 'package:bcs_daily_news/app.dart';
import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/services/notices.dart';
import 'package:bcs_daily_news/ui/pages/contact_page.dart';
import 'package:bcs_daily_news/ui/pages/help_page.dart';
import 'package:bcs_daily_news/ui/pages/licences_page.dart';
import 'package:bcs_daily_news/ui/pages/privacy_page.dart';
import 'package:bcs_daily_news/ui/pages/settings_page.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/away.dart';
import 'support/data.dart';

/// A phone that is slow to answer, or can't.
class _OtherNotices extends FakeNotices {
  _OtherNotices(super.settings, this.answer);

  final Future<bool> Function() answer;

  @override
  Future<bool> allowed() => answer();
}

void main() {
  bool isOn(WidgetTester tester, String row) => tester.widget<Switch>(find.descendant(of: find.widgetWithText(SwitchRow, row), matching: find.byType(Switch))).value;

  Future<void> showWith(TestApp app, Notices notices) async {
    await app.show(const Scaffold());
    await app.tester.pumpWidget(App(key: UniqueKey(), boot: app.boot, notices: notices, home: const SettingsPage()));
    await app.settle();
  }

  testWidgets('a switch is on only while the phone lets the notice through', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(const SettingsPage());
    expect(isOn(tester, S.setDaily), isTrue);
    expect(find.byType(StatusBand), findsNothing);

    await away(app, () => app.notices.isAllowed = false);
    expect(isOn(tester, S.setDaily), isFalse);
    expect(find.text(S.setBlocked), findsOneWidget);
    // The reader's own choice stays.
    expect(app.settings.dailyNotice, isTrue);
    await app.tap(find.text(S.btnTurnOn));
    expect(app.notices.asked, ['allow']);
    await app.tap(find.text(S.setDaily));
    expect(app.notices.asked, ['allow', 'allow']);
    expect(app.settings.dailyNotice, isTrue);
    expect(isOn(tester, S.setDaily), isFalse);

    await away(app, () => app.notices.isAllowed = true);
    expect(isOn(tester, S.setDaily), isTrue);
    expect(find.byType(StatusBand), findsNothing);
    // On to off and on again asks nothing of a phone that agrees.
    await app.tap(find.text(S.setDaily));
    expect((app.settings.dailyNotice, isOn(tester, S.setDaily)), (false, false));
    await app.tap(find.byType(Switch).first);
    expect((app.settings.dailyNotice, isOn(tester, S.setDaily)), (true, true));
    expect(app.notices.asked, hasLength(2));
  });

  testWidgets('without animations a row is there at once', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(const SettingsPage(), still: true);
    for (final on in [true, false, true]) {
      await tester.tap(find.text(S.setEvening));
      await tester.pump();
      expect(find.text(S.setEveningTime), on ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
      await app.settle();
    }
  });

  testWidgets('turning the morning notification on asks the phone, once', (tester) async {
    final app = await TestApp.open(tester, settings: {'dailyNotice': false});
    app.notices.isAllowed = false;
    await app.show(const SettingsPage());
    // Nobody misses what nobody wants.
    expect(find.byType(StatusBand), findsNothing);
    await app.tap(find.text(S.setDaily));
    expect(app.settings.dailyNotice, isTrue);
    expect(app.notices.asked, ['allow']);
    expect(find.text(S.setBlocked), findsOneWidget);
    final press = tester.widget<TextButton>(find.widgetWithText(TextButton, S.btnTurnOn)).onPressed!;
    press();
    press();
    await app.settle();
    expect(app.notices.asked, ['allow', 'allow']);
  });

  testWidgets('the evening reminder is a matter of its own', (tester) async {
    final app = await TestApp.open(tester, settings: {'eveningNotice': true});
    app.notices.isEveningAllowed = false;
    await app.show(const SettingsPage());
    expect((isOn(tester, S.setDaily), isOn(tester, S.setEvening)), (true, false));
    expect(find.text(S.setBlockedOne), findsOneWidget);
    expect(find.text(S.setEveningTime), findsNothing);
    // It is about the row above it.
    expect(tester.getTopLeft(find.byType(StatusBand)).dy, tester.getBottomLeft(find.widgetWithText(SwitchRow, S.setEvening)).dy);
    await app.tap(find.text(S.btnTurnOn));
    expect(app.notices.asked, ['allow']);
    // With everything blocked that is said once, and as it is.
    await away(app, () => app.notices.isAllowed = false);
    expect(find.text(S.setBlocked), findsOneWidget);
    expect(find.byType(StatusBand), findsOneWidget);
    await away(app, () => app.notices.isAllowed = app.notices.isEveningAllowed = true);
    expect(find.byType(StatusBand), findsNothing);
    expect(find.text(S.setEveningTime), findsOneWidget);

    // And with only the evening wanted.
    await app.tap(find.text(S.setDaily));
    await away(app, () => app.notices.isAllowed = app.notices.isEveningAllowed = false);
    expect(find.text(S.setBlocked), findsOneWidget);
    expect(tester.getTopLeft(find.byType(StatusBand)).dy, tester.getBottomLeft(find.widgetWithText(SwitchRow, S.setEvening)).dy);
  });

  testWidgets('its hour is one of five', (tester) async {
    final app = await TestApp.open(tester);
    // Wherever this test runs, the hour is Bangladesh's.
    String row(String hour) => S.dhakaTime(hour, abroad: isAbroad(app.now));
    await app.show(const SettingsPage());
    expect(find.text(S.setEveningTime), findsNothing);
    await app.tap(find.text(S.setEvening));
    expect(app.settings.eveningNotice, isTrue);
    expect(app.notices.asked, isEmpty);
    expect(find.text(row('রাত ৯টা')), findsOneWidget);
    await app.tap(find.text(S.setEveningTime));
    for (final hour in S.setEveningTimes) {
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.text(hour)), findsOneWidget);
    }
    await app.shot('settings_hour');
    await app.tap(find.text('রাত ১১টা'));
    expect(app.settings.eveningHour, 23);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text(row('রাত ১১টা')), findsOneWidget);
    // Going back changes nothing.
    await app.tap(find.text(S.setEveningTime));
    app.navigator.currentState!.pop();
    await app.settle();
    expect(app.settings.eveningHour, 23);
    await app.tap(find.text(S.setEvening));
    expect(find.text(S.setEveningTime), findsNothing);
  });

  testWidgets('the theme and the size of the text', (tester) async {
    final app = await TestApp.open(tester), phone = <MethodCall>[];
    const channel = MethodChannel('bcs/system');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      phone.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await app.show(const SettingsPage());
    Brightness look() => Theme.of(tester.element(find.byType(SettingsPage))).brightness;
    expect(find.text(S.setThemeSystem), findsOneWidget);
    expect(look(), Brightness.light);
    await app.tap(find.text(S.setTheme));
    await app.shot('settings_theme');
    await app.tap(find.text(S.setThemeDark));
    expect(app.settings.themeMode, ThemeMode.dark);
    // Android's launch screen is to be dark as well.
    expect(
      [
        for (final c in phone)
          if (c.method == 'theme') c.arguments,
      ],
      ['dark'],
    );
    expect(find.text(S.setThemeDark), findsOneWidget);
    expect(look(), Brightness.dark);
    final before = tester.getSize(find.text(S.setTextSample)).height;
    await app.tap(find.bySemanticsLabel(S.setTextSizes.last));
    expect(app.settings.textSize, 1.5);
    expect(tester.getSize(find.text(S.setTextSample)).height, greaterThan(before));
  });

  testWidgets('the phone\'s own size of text, changed while the app is open, lays the pages out anew', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    final headline = feedText(app.library.latest!.stories.first.headline), before = tester.getSize(headline).height;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    await app.settle();
    expect(tester.getSize(headline).height, greaterThan(before * 1.2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('what the editions take, as they come', (tester) async {
    final app = await TestApp.open(tester, without: 2);
    await app.show(const SettingsPage(), size: const Size(360, 1200));
    expect(find.textContaining('ফোনে ১২টি সংখ্যা · ০.'), findsOneWidget);
    app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
    await tester.runAsync(app.boot.sync.run);
    await app.settle();
    expect(find.textContaining('ফোনে ১৪টি সংখ্যা · ০.'), findsOneWidget);
    // It only tells.
    expect(tester.widget<ListRow>(find.widgetWithText(ListRow, S.setStorage)).onTap, isNull);
    expect(find.text(S.setVersion('১.০.০')), findsOneWidget);
  });

  testWidgets('its rows lead on, and nothing listens once it is left', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(const Scaffold());
    app.go.settings();
    await app.settle();
    for (final (row, page) in [(S.setNotifHelp, HelpPage), (S.setPrivacy, PrivacyPage), (S.aboutContact, ContactPage), (S.setLicences, LicencesPage)]) {
      await tester.scrollUntilVisible(find.text(row), 100, scrollable: find.byType(Scrollable).first);
      await app.tap(find.text(row));
      expect(find.byType(page), findsOneWidget);
      app.navigator.currentState!.pop();
      await app.settle();
    }
    app.navigator.currentState!.pop();
    await app.settle();
    await away(app);
    expect(find.byType(SettingsPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('it shows nothing it doesn\'t know yet, and the reader\'s choice if the phone can\'t say', (tester) async {
    final app = await TestApp.open(tester);
    final answer = Completer<bool>();
    await showWith(app, _OtherNotices(app.settings, () => answer.future));
    expect(find.byType(SwitchRow), findsNothing);
    answer.complete(false);
    await app.settle();
    expect(isOn(tester, S.setDaily), isFalse);

    await showWith(app, _OtherNotices(app.settings, () async => throw PlatformException(code: 'none')));
    expect(isOn(tester, S.setDaily), isTrue);
    expect(isOn(tester, S.setEvening), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits every shape', (tester) async {
    final app = await TestApp.open(tester, settings: {'eveningNotice': true});
    await app.everyShape(const SettingsPage(), 'settings');
    Future<void> whole(String name, {bool dark = false}) async {
      await app.show(const SettingsPage(), size: const Size(360, 1000), dark: dark);
      await app.shot('settings_whole$name');
      await app.show(const SettingsPage(), size: const Size(320, 2400), textScale: 2, bold: true, dark: dark, still: true);
      expect(tester.takeException(), isNull);
      await app.shot('settings_whole${name}_large');
    }

    await whole('');
    await whole('_dark', dark: true);
    app.notices.isEveningAllowed = false;
    await whole('_evening');
    app.notices.isAllowed = false;
    await whole('_blocked');
    await app.everyShape(const SettingsPage(), 'settings_blocked', then: () => tester.ensureVisible(find.text(S.setBlocked, skipOffstage: false)).then((_) => app.settle()));
  });
}
