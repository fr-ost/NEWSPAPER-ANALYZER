/// Headlines and questions, whose lines are chosen with more care than those
/// of running text.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/figures.dart';

/// A headline, or the question of a quiz.
class Headline extends StatefulWidget {
  const Headline(this.text, {required this.style, super.key});

  final String text;
  final TextStyle style;

  @override
  State<Headline> createState() => _HeadlineState();
}

class _HeadlineState extends State<Headline> {
  /// What it was measured for last, and how it is set then.
  (String, TextStyle, TextScaler, double)? _case;
  String _set = '';

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final Headline(:text, :style) = widget;
      final scaler = MediaQuery.textScalerOf(context);
      final look = DefaultTextStyle.of(context).style.merge(style).copyWith(fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null);
      final now = (text, look, scaler, box.maxWidth);
      if (now != _case) {
        _case = now;
        _set = setHeadline(text, look, scaler, box.maxWidth);
      }
      return Text.rich(_spans(_set, look), style: style, semanticsLabel: text);
    },
  );
}

/// [text] with no-break spaces where its lines are better for them: an amount
/// stays with its unit, and no short word stands alone on the last line. Not
/// at any price: held together blindly, a long piece was torn inside a word
/// or left the line before it half empty.
String setHeadline(String text, TextStyle style, TextScaler scaler, double width) {
  if (!width.isFinite) return text;
  final amounts = [
    for (final s in figureSpans(text))
      if (text.substring(s.start, s.end).contains(' ')) s,
  ];

  int flaws(String set) {
    final painter = TextPainter(
      text: TextSpan(style: style, children: [_spans(set, style)]),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: width);
    // Where each line after the first one begins.
    final starts = <int>[];
    for (var at = 0; ;) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      if (end <= at) break;
      at = end;
      while (at < set.length && set[at] == ' ') {
        at++;
      }
      if (at >= set.length) break;
      starts.add(at);
    }
    final lines = painter.computeLineMetrics();
    painter.dispose();
    if (starts.isEmpty) return 0;
    final last = set.substring(starts.last);
    var sum = last.length <= 12 && !last.contains(_space) ? 4 : 0;
    sum += 5 * amounts.where((s) => starts.any((i) => i > s.start && i < s.end)).length;
    for (final (i, start) in starts.take(lines.length - 1).indexed) {
      if (!_mayEnd.hasMatch(set.substring(start - 1, start + 1))) sum += 100;
      // A short line that ends with a comma looks as if it were meant so.
      if (lines[i].width < width * 0.45) sum += _pause.hasMatch(set.substring(0, start)) ? 2 : 6;
    }
    return sum;
  }

  // What may be held together, in every combination: an amount held alone can
  // push a short word onto a line of its own, and only both make it right.
  final at = text.lastIndexOf(' ');
  final pieces = [for (final s in amounts.take(4)) (s.start, s.end), if (at > 0) (at, at + 1)];
  var best = text, fewest = flaws(text);
  for (var chosen = 1; fewest > 0 && chosen < 1 << pieces.length; chosen++) {
    var set = text;
    for (final (i, (start, end)) in pieces.indexed) {
      if (chosen >> i & 1 == 1) set = set.replaceRange(start, end, set.substring(start, end).replaceAll(' ', '\u00A0'));
    }
    final now = flaws(set);
    if (now < fewest) (best, fewest) = (set, now);
  }
  return best;
}

/// Where a line may end: at a space, a hyphen, a dash or a stroke.
final _mayEnd = RegExp('^[ /\u2013\u2014-]|\u2014\$');
final _space = RegExp('[ \u00A0]');
final _pause = RegExp(r'[,;:।?!] *$');

/// A no-break space doesn't take a style's word spacing, but it does take
/// letter spacing: with that it is as wide as the other spaces.
TextSpan _spans(String set, TextStyle style) => TextSpan(
  children: [
    for (final (i, part) in set.split('\u00A0').indexed) ...[
      if (i > 0)
        TextSpan(
          text: '\u00A0',
          style: TextStyle(letterSpacing: style.wordSpacing),
        ),
      TextSpan(text: part),
    ],
  ],
);
