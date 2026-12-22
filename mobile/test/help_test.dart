import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/ui/pages/help_page.dart';
import 'package:bcs_daily_news/ui/widgets/bare_number.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/away.dart';

/// The phone itself, as MainActivity.kt tells of it.
class _Phone {
  _Phone(WidgetTester tester) {
    const channel = MethodChannel('bcs/system');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'state') return {'maker': maker, 'sdk': 34, 'free': free, 'restricted': false};
      opened.add(call.method);
      return opens;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  }

  String maker = 'google';
  bool free = false;

  /// It has the page that is asked for.
  bool opens = true;
  final opened = <String>[];
}

void main() {
  /// The steps from the first: their number, how it looks, and what they say.
  /// x for a filled bubble, o for a ring, a dot for only the number.
  List<(String, String)> steps(WidgetTester tester) {
    final found = <(double, String, String)>[];
    for (final e in find.byType(Bubble).evaluate()) {
      final b = e.widget as Bubble;
      found.add((tester.getTopLeft(find.byWidget(b)).dy, b.label, b.mark == Mark.filled ? 'x' : 'o'));
    }
    for (final e in find.byType(BareNumber).evaluate()) {
      final n = e.widget as BareNumber;
      found.add((tester.getTopLeft(find.byWidget(n)).dy, n.number, '.'));
    }
    found.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, number, look) in found) (number, look)];
  }

  List<(String, String)> of(String looks) => [for (var i = 0; i < looks.length; i++) (bnDigits(i + 1), looks[i])];

  testWidgets('a phone that lets everything through has nothing left to do', (tester) async {
    final app = await TestApp.open(tester);
    _Phone(tester).free = true;
    await app.show(const HelpPage());
    expect(steps(tester), of('xx.'));
    for (final text in [S.help1, S.help2, S.helpStopped, S.helpNote]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text(S.btnOk), findsNWidgets(2));
    expect(find.text(S.helpAlarm(abroad: isAbroad(app.now))), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('the permission is asked for here, and the step fills in on the way back', (tester) async {
    final app = await TestApp.open(tester);
    final phone = _Phone(tester);
    app.notices.isAllowed = false;
    await app.show(const HelpPage());
    expect(steps(tester), of('oo.'));
    await app.tap(find.text(S.btnTurnOn));
    expect(app.notices.asked, ['allow']);
    expect(steps(tester), of('oo.'));
    await away(app, () => app.notices.isAllowed = true);
    expect(steps(tester), of('xo.'));
    expect(find.text(S.btnTurnOn), findsNothing);
    expect(phone.opened, isEmpty);
  });

  testWidgets('it knows what the reader wants, not only what the phone allows', (tester) async {
    final app = await TestApp.open(tester, settings: {'dailyNotice': false});
    _Phone(tester);
    await app.show(const HelpPage());
    // Turned off in the app: no question to the phone.
    expect(steps(tester), of('oo.'));
    await app.tap(find.text(S.btnTurnOn));
    expect(app.settings.dailyNotice, isTrue);
    expect(app.notices.asked, isEmpty);
    expect(steps(tester), of('xo.'));
    // The evening's own notice counts if the reader wants it, and only then.
    await away(app, () => app.notices.isEveningAllowed = false);
    expect(steps(tester), of('xo.'));
    app.settings.eveningNotice = true;
    await app.settle();
    expect(steps(tester), of('oo.'));
    // With the evening's alone the morning's stays off.
    app.settings.dailyNotice = false;
    await app.settle();
    await app.tap(find.text(S.btnTurnOn));
    expect(app.settings.dailyNotice, isFalse);
    expect(app.notices.asked, ['allow']);
    await away(app, () => app.notices.isEveningAllowed = true);
    expect(steps(tester), of('xo.'));
  });

  testWidgets('the alarm is a step only on a phone that holds it back', (tester) async {
    final app = await TestApp.open(tester);
    _Phone(tester);
    app.notices.isPunctual = false;
    await app.show(const HelpPage());
    expect(steps(tester), of('xoo.'));
    final top = tester.getTopLeft(find.text(S.helpAlarm(abroad: isAbroad(app.now)))).dy;
    expect(top, lessThan(tester.getTopLeft(find.text(S.help2)).dy));
    await app.tap(find.text(S.helpBtn).first);
    expect(app.notices.asked, ['askPunctual']);
    // Seen to, it doesn't vanish under the reader's eyes.
    await away(app, () => app.notices.isPunctual = true);
    expect(steps(tester), of('xxo.'));
    await app.show(const HelpPage());
    expect(find.text(S.helpAlarm(abroad: isAbroad(app.now))), findsNothing);
  });

  testWidgets('the battery\'s page opens, or the page says that it can\'t', (tester) async {
    final app = await TestApp.open(tester);
    final phone = _Phone(tester);
    await app.show(const HelpPage());
    await app.tap(find.text(S.helpBtn));
    expect(phone.opened, ['batterySettings']);
    expect(find.text(S.errSettings), findsNothing);
    await away(app, () => phone.free = true);
    expect(steps(tester), of('xx.'));

    phone
      ..free = false
      ..opens = false;
    await app.show(const HelpPage());
    await app.tap(find.text(S.helpBtn));
    expect(find.text(S.errSettings), findsOneWidget);
  });

  testWidgets('each maker has its line, and others none', (tester) async {
    final app = await TestApp.open(tester);
    final phone = _Phone(tester);
    const lines = [S.helpXiaomi, S.helpOppo, S.helpTecno, S.helpSamsung];
    for (final (maker, line, page) in [
      ('xiaomi', S.helpXiaomi, true), ('redmi', S.helpXiaomi, true), ('poco', S.helpXiaomi, true), //
      ('realme', S.helpOppo, true), ('oppo', S.helpOppo, true), //
      ('tecno mobile limited', S.helpTecno, false), ('infinix mobility limited', S.helpTecno, false), ('itel mobile limited', S.helpTecno, false), //
      ('samsung', S.helpSamsung, false), ('google', null, false), ('hmd global', null, false), ('', null, false),
    ]) {
      phone
        ..maker = maker
        ..opened.clear();
      await app.show(const HelpPage(), size: const Size(360, 1000));
      expect(steps(tester), of(line == null ? 'xo.' : 'xo..'), reason: maker);
      for (final l in lines) {
        expect(find.text(l), l == line ? findsOneWidget : findsNothing, reason: maker);
      }
      // On some phones the switch is on the page about the app.
      expect(find.text(S.helpBtn), findsNWidgets(page ? 2 : 1), reason: maker);
      if (page) {
        await app.tap(find.text(S.helpBtn).last);
        expect(phone.opened, ['appSettings']);
      }
    }
  });

  testWidgets('each step is one sentence for TalkBack, with how it stands', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await TestApp.open(tester);
    _Phone(tester);
    await app.show(const HelpPage());
    expect(find.bySemanticsLabel('১, ${S.help1}, ${S.btnOk}'), findsOneWidget);
    expect(find.bySemanticsLabel('২, ${S.help2}, ${S.pracNew}'), findsOneWidget);
    expect(find.bySemanticsLabel('৩, ${S.helpStopped}'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('fits every shape', (tester) async {
    final app = await TestApp.open(tester);
    final phone = _Phone(tester)..maker = 'xiaomi';
    app.notices.isPunctual = false;
    await app.everyShape(const HelpPage(), 'help');
    await app.show(const HelpPage(), size: const Size(320, 1900), textScale: 2, bold: true);
    expect(tester.takeException(), isNull);
    await app.shot('help_whole_large');
    app.notices
      ..isPunctual = true
      ..isAllowed = false;
    phone.maker = 'samsung';
    await app.show(const HelpPage(), dark: true);
    await app.shot('help_blocked');
    app.notices.isAllowed = phone.free = true;
    await app.show(const HelpPage());
    await app.shot('help_fine');
  });
}
