import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/domain/streak.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/answer_sheet.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/marker_text.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/streak.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/data.dart';
import 'support/shots.dart';

/// Bengali letters hang from one line, so none is ever spaced out; and what
/// is behind a text is measured with the text's own style.
void checkType(WidgetTester tester) {
  for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
    p.text.visitChildren((span) {
      final style = span.style;
      expect(style?.letterSpacing ?? 0, 0, reason: p.text.toPlainText());
      return true;
    });
  }
}

void main() {
  final edition = Edition.fromJson(seedEditions.first);
  for (final (dark, scale, bold) in [(false, 1.0, false), (true, 1.0, false), (false, 2.0, false), (false, 1.0, true)]) {
    final name = '${dark ? 'dark' : 'light'}${scale == 1 ? '' : '_large'}${bold ? '_bold' : ''}';
    testWidgets('shared pieces, $name', (tester) async {
      final answers = ValueNotifier<Answers>(const {});
      await shoot(
        tester,
        'pieces_$name',
        dark: dark,
        bold: bold,
        textScale: scale,
        size: Size(360, scale == 1 ? 1180 : 2400),
        Scaffold(
          appBar: const TopBar(title: 'সেটিংস'),
          body: Builder(
            builder: (context) => ListView(
              children: [
                const PageTitle('আর্কাইভ', note: '১৪টি সংখ্যা ফোনে আছে'),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: DoubleRule(),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 12),
                  child: Row(
                    children: [
                      const NumeralBox('২২'),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text('মঙ্গলবার', style: Type.heading.copyWith(color: context.palette.ink)),
                      ),
                    ],
                  ),
                ),
                const StatusBand('অফলাইন · সর্বশেষ হালনাগাদ গতকাল রাত ১১টা', action: 'আবার দেখুন'),
                BubbleRow(
                  bubble: const Bubble('২'),
                  onTap: () {},
                  child: Text(edition.stories[1].headline, style: Type.headline.copyWith(color: context.palette.ink)),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
                  child: SectionHead('প্রিলির জন্য মনে রাখুন', note: 'প্রতিবেদন থেকে'),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: MarkerText('অন্তর্ভুক্তিহীনতার বার্ষিক অর্থনৈতিক ক্ষতি ৪.৭ বিলিয়ন ডলার থেকে ১৫.৮ বিলিয়ন ডলার পর্যন্ত, যা জিডিপির ১ থেকে ৩.৩ শতাংশের সমান।'),
                ),
                const BlockHead('আজকের অনুশীলনী', note: '২টি প্রশ্ন'),
                ValueListenableBuilder(
                  valueListenable: answers,
                  builder: (context, a, _) => AnswerSheet(questions: edition.mcqs, answers: a, onTap: (_) {}),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
                  child: MainButton('উত্তর দিন', onPressed: () {}),
                ),
                StreakStrip(
                  streak: const Streak(current: 4, longest: 9, doneToday: false, total: 20),
                  days: const {'2026-12-21', '2026-12-20', '2026-12-19', '2026-12-18'},
                  first: DateTime.utc(2026, 12, 9),
                  without: const {},
                  today: DateTime.utc(2026, 12, 22),
                  date: DateTime.utc(2026, 12, 22),
                ),
                Row(
                  children: [
                    QuietButton('PDF', icon: Icons.picture_as_pdf_outlined, onPressed: () {}),
                    QuietButton('শেয়ার করুন', icon: Icons.share_outlined, onPressed: () {}),
                  ],
                ),
                ListRow(
                  'সকাল ৮টার নোটিফিকেশন',
                  note: 'চালু',
                  trailing: Switch(value: true, onChanged: (_) {}),
                  onTap: () {},
                ),
                const EmptyNote(title: 'এখনো কিছু সংরক্ষণ করেননি', body: 'খবর বা প্রশ্নের উপরের চিহ্নে চাপ দিলে তা এখানে থাকবে।', action: 'আজকের সংখ্যা দেখুন'),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      checkType(tester);
      answers.value = {edition.mcqs[0].id: (edition.mcqs[0].answer + 1) % 4, edition.mcqs[1].id: edition.mcqs[1].answer};
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      await savePicture(tester, tester.allWidgets.whereType<RepaintBoundary>().first.key! as GlobalKey, 'pieces_${name}_filling', 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
