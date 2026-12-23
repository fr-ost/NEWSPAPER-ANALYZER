import 'package:bcs_daily_news/core/figures.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/headline.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/data.dart';

/// The lines of [set] at this width.
List<String> lines(String set, TextStyle style, double width, {double scale = 1}) {
  final painter = TextPainter(
    text: TextSpan(text: set, style: style),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.linear(scale),
  )..layout(maxWidth: width);
  final out = <String>[];
  for (var at = 0; at < set.length;) {
    final end = painter.getLineBoundary(TextPosition(offset: at)).end;
    out.add(set.substring(at, end).trimRight());
    at = end;
    while (at < set.length && set[at] == ' ') {
      at++;
    }
  }
  painter.dispose();
  return out;
}

void main() {
  String set(String text, double width, {TextStyle style = Type.headline, double scale = 1}) => setHeadline(text, style, TextScaler.linear(scale), width);

  test('an amount stays with its unit, and the last word with the one before', () {
    const text = 'সরকারি ভর্তুকির নামে ব্যাংকে জমা পড়ে আছে ৪২ হাজার কোটি টাকার অলস আমানত, দেখাল গবেষণা';
    var held = 0;
    for (var width = 220.0; width < 420; width += 10) {
      final plain = lines(text, Type.headline, width), now = lines(set(text, width), Type.headline, width);
      if (plain.any((l) => l.contains('৪২') && !l.contains('টাকার')) && now.any((l) => l.contains('৪২\u00A0হাজার\u00A0কোটি\u00A0টাকার'))) held++;
      if (plain.last == 'গবেষণা') expect(now.last, isNot('গবেষণা'), reason: '$width');
    }
    expect(held, greaterThan(3));
    // Nothing to do, nothing done.
    expect(set('ক খ', 300), 'ক খ');
    expect(set('', 300), '');
    expect(set(text, double.infinity), text);
  });

  test('where only the two together make it right, they are held together', () {
    const text = 'চলতি ২০২৬–২৭ অর্থবছরের প্রথম তিন মাসে সরকার কোন উৎস থেকে নিট ৪৬ হাজার ১৯ কোটি টাকা ঋণ নিয়েছে?';
    var both = 0;
    for (var width = 236.0; width < 420; width += 4) {
      final plain = lines(text, Type.question, width), now = lines(set(text, width, style: Type.question), Type.question, width);
      bool parted(List<String> lines) => !lines.any((l) => l.replaceAll('\u00A0', ' ').contains('৪৬ হাজার ১৯ কোটি টাকা'));
      bool alone(List<String> lines) => lines.last == 'নিয়েছে?';
      expect(alone(now) && parted(now), isFalse, reason: '$width');
      if (parted(plain) && !parted(now) && !alone(now) && set(text, width, style: Type.question).endsWith('ঋণ\u00A0নিয়েছে?')) both++;
    }
    expect(both, greaterThan(0));
  });

  test('a line may be short where the sentence rests', () {
    const text = 'উন্নয়ন ব্যয় কমছে, ৮ লাখ ৩৩ হাজার কোটি টাকার ৯ মাসের বাজেটের প্রাথমিক সিদ্ধান্ত';
    var rests = 0;
    for (var width = 236.0; width < 420; width += 4) {
      final now = lines(set(text, width), Type.headline, width);
      if (now.first == 'উন্নয়ন ব্যয় কমছে,' && now[1].startsWith('৮\u00A0লাখ\u00A0৩৩\u00A0হাজার\u00A0কোটি\u00A0টাকার')) rests++;
    }
    expect(rests, greaterThan(3));
  });

  test('no word is torn for it, nor a line left half empty without need', () {
    // Held together, the amount is wider than the line.
    const long = 'মজুরি বেড়ে হবে ১২ হাজার ৫০০ কোটি টাকা';
    bool whole(String text, List<String> lines) => lines.join(' ').replaceAll('\u00A0', ' ') == text;
    expect(whole(long, lines(unbroken(long, figureSpans(long)), Type.headline, 130)), isFalse);
    expect(whole(long, lines(set(long, 130), Type.headline, 130)), isTrue);
    var seen = 0;
    for (final e in seedEditions) {
      for (final s in e['stories']! as List) {
        final text = (s as Map)['headline']! as String;
        for (final (width, scale) in [(236.0, 1.3), (276.0, 1.0), (327.0, 1.15)]) {
          // A long word that doesn't fit anyway is no fault of ours, nor is
          // one with a hyphen torn.
          if (!whole(text, lines(text, Type.headline, width, scale: scale))) continue;
          final now = lines(set(text, width, scale: scale), Type.headline, width, scale: scale);
          expect(whole(text, now), isTrue, reason: now.join('|'));
          seen++;
        }
      }
    }
    expect(seen, greaterThan(100));
  });

  test('what has to end early ends with a whole word', () {
    TextSpan plain(String s) => TextSpan(text: s, style: Type.excerpt);
    var cut = 0;
    for (final e in seedEditions) {
      final story = (e['stories']! as List).first as Map, text = (story['what_happened']! as String).replaceAll('\n', ' '), headline = story['headline']! as String;
      for (final (width, scale) in [(280.0, 1.3), (320.0, 1.0), (320.0, 1.3), (371.0, 1.0)]) {
        final scaler = TextScaler.linear(scale), said = cutToWord(unbroken(text, figureSpans(text)), 3, plain, scaler, width);
        for (final (whole, part) in [(text, said), (headline, setHeadline(headline, Type.headlineSmall, scaler, width - 60, lines: 2))]) {
          final now = part.replaceAll('\u00A0', ' ');
          if (now == whole) continue;
          cut++;
          expect(now, endsWith('…'));
          // The next letter of the whole is a space, or the comma left out.
          expect(whole, startsWith(now.substring(0, now.length - 1)));
          expect(whole.substring(now.length - 1), matches(r'^[,;:–—-]?( |$)'), reason: now);
        }
        // Three full lines, or nearly.
        final set = lines(said, Type.excerpt, width, scale: scale);
        expect(set, hasLength(lessThanOrEqualTo(3)));
        if (said.endsWith('…')) expect(set, hasLength(3));
      }
    }
    expect(cut, greaterThan(40));
    // An amount that doesn't fit goes with its number. One endless word is left to the ellipsis.
    const amount = 'বরাদ্দ ৪২\u00A0হাজার\u00A0কোটি\u00A0টাকা';
    expect({for (var w = 60.0; w < 220; w += 5) cutToWord(amount, 1, plain, TextScaler.noScaling, w)}, {amount, 'বরাদ্দ…'});
    expect(cutToWord('ক' * 90, 1, plain, TextScaler.noScaling, 100), 'ক' * 90);
    expect(cutToWord('', 1, plain, TextScaler.noScaling, 100), '');
  });

  test('a headline loses no word for the sake of its lines', () {
    const text = 'উন্নয়ন ব্যয় কমছে, ৮ লাখ ৩৩ হাজার কোটি টাকার ৯ মাসের বাজেটের প্রাথমিক সিদ্ধান্ত';
    var full = 0;
    for (var width = 220.0; width < 420; width += 2) {
      if (lines(text, Type.headline, width).length > 2) continue;
      expect(setHeadline(text, Type.headline, TextScaler.noScaling, width, lines: 2).replaceAll('\u00A0', ' '), text, reason: '$width');
      full++;
    }
    expect(full, greaterThan(10));
  });

  testWidgets('its spaces are all as wide, and a screen reader hears the plain text', (tester) async {
    final semantics = tester.ensureSemantics();
    const text = 'মূল মজুরি বাড়ছে ৫৬ দশমিক ৬৫ শতাংশ';
    double? width;
    for (var w = 100.0; w < 300 && width == null; w += 2) {
      if (set(text, w).contains('\u00A0')) width = w;
    }
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: width,
            child: const Headline(text, style: Type.headline),
          ),
        ),
      ),
    );
    final box = tester.renderObject<RenderParagraph>(find.byType(RichText)), shown = box.text.toPlainText(includeSemanticsLabels: false);
    expect(shown.replaceAll('\u00A0', ' '), text);
    double space(int at) => box.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).single.toRect().width;
    final held = shown.indexOf('\u00A0'), free = shown.indexOf(' ');
    expect(space(held), closeTo(space(free), 0.05));
    expect(find.bySemanticsLabel(text), findsOneWidget);
    semantics.dispose();
  });
}
