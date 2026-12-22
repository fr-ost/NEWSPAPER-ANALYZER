import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/domain/streak.dart';
import 'package:bcs_daily_news/ui/widgets/choice.dart';
import 'package:bcs_daily_news/ui/widgets/streak.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';

void main() {
  /// Presses what is called [name] as TalkBack does: through its action, not
  /// with a finger on the glass.
  Future<void> press(TestApp app, String name) async {
    final what = find.semantics.byLabel(name);
    expect(what, isSemantics(isButton: true, hasTapAction: true), reason: name);
    app.tester.semantics.tap(what);
    await app.settle();
  }

  testWidgets('TalkBack can press what is spoken as one thing', (tester) async {
    final app = await TestApp.open(tester);
    final semantics = tester.ensureSemantics();
    var chosen = 'খবর', rule = 0;
    await app.show(
      Scaffold(
        body: StatefulBuilder(
          builder: (_, set) => ListView(
            children: [
              ChoiceRow(options: const [('খবর', 'খবর'), ('প্রশ্ন', 'প্রশ্ন')], selected: chosen, onSelect: (v) => set(() => chosen = v)),
              const TextSizeChooser(),
              StreakStrip(streak: Streak.none, days: const {}, today: DateTime.utc(2026, 12, 22), date: DateTime.utc(2026, 12, 22), onTap: () => rule++),
            ],
          ),
        ),
      ),
    );
    await press(app, 'প্রশ্ন');
    expect(chosen, 'প্রশ্ন');
    await press(app, S.setTextSizes.last);
    expect(app.settings.textSize, greaterThan(1));
    await press(app, '${S.streakTitle}, ${S.streakZero}');
    expect(rule, 1);
    semantics.dispose();
  });

  testWidgets('and the four tabs', (tester) async {
    final app = await TestApp.open(tester);
    final semantics = tester.ensureSemantics();
    await app.show(null);
    for (final tab in [S.tabPractice, S.tabArchive, S.tabMe, S.tabToday]) {
      await press(app, '$tab, ট্যাব');
      expect(find.semantics.byLabel('$tab, ট্যাব'), isSemantics(isSelected: true));
    }
    semantics.dispose();
  });
}
