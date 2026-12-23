/// Headlines and questions, whose lines are chosen with more care than those
/// of running text, and texts that end before they are over.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/figures.dart';
import 'paper.dart' show setText;

/// A headline, or the question of a quiz; as much of it as fits on [lines].
class Headline extends StatefulWidget {
  const Headline(this.text, {required this.style, this.lines, this.heights, super.key});

  final String text;
  final TextStyle style;
  final int? lines;
  final TextHeightBehavior? heights;

  @override
  State<Headline> createState() => _HeadlineState();
}

class _HeadlineState extends State<Headline> {
  /// What it was measured for last, and how it is set then.
  (String, TextStyle, TextScaler, double, int?)? _case;
  String _set = '';

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final Headline(:text, :style, :lines) = widget;
      final scaler = MediaQuery.textScalerOf(context), look = _lookOf(context, style);
      final now = (text, look, scaler, box.maxWidth, lines);
      if (now != _case) {
        _case = now;
        _set = setHeadline(text, look, scaler, box.maxWidth, lines: lines);
      }
      return Text.rich(_spans(_set, look), style: style, maxLines: lines, overflow: lines == null ? null : TextOverflow.ellipsis, textHeightBehavior: widget.heights, semanticsLabel: text);
    },
  );
}

/// The beginning of a running text, on [lines] lines.
class Teaser extends StatelessWidget {
  const Teaser(this.text, {required this.style, required this.lines, super.key});

  final String text;
  final TextStyle style;
  final int lines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final look = _lookOf(context, style);
      final set = cutToWord(setText(context, text), lines, (s) => TextSpan(text: s, style: look), MediaQuery.textScalerOf(context), box.maxWidth);
      return Text(set, style: style, maxLines: lines, overflow: TextOverflow.ellipsis, semanticsLabel: text);
    },
  );
}

/// [style] as a [Text] shows it here.
TextStyle _lookOf(BuildContext context, TextStyle style) => DefaultTextStyle.of(context).style.merge(style).copyWith(fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null);

/// [text], or as many whole words of it as [lines] lines hold with an ellipsis
/// behind them: half of a number is another number.
String cutToWord(String text, int lines, TextSpan Function(String) set, TextScaler scaler, double width) {
  /// Null if [s] fits, else where the last line ends.
  int? over(String s) {
    final painter = TextPainter(text: set(s), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: lines)..layout(maxWidth: width);
    final end = painter.didExceedMaxLines ? painter.getPositionForOffset(Offset(width, painter.height - 1)).offset : null;
    painter.dispose();
    return end;
  }

  if (!width.isFinite) return text;
  for (var end = over(text); end != null && end > 0;) {
    // An amount that is held together goes as a whole.
    end = text.lastIndexOf(' ', end - 1);
    if (end <= 0) break;
    final cut = '${text.substring(0, end).replaceFirst(RegExp('[ ,;:\u2013\u2014-]+\$'), '')}\u2026';
    if (over(cut) == null) return cut;
  }
  return text;
}

/// [text] with no-break spaces where its lines are better for them: an amount
/// stays with its unit, and no short word stands alone on the last line. Not
/// at any price: held together blindly, a long piece was torn inside a word
/// or left the line before it half empty. On [lines] lines, if given.
String setHeadline(String text, TextStyle style, TextScaler scaler, double width, {int? lines}) {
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
    final metrics = painter.computeLineMetrics();
    painter.dispose();
    if (starts.isEmpty) return 0;
    final last = set.substring(starts.last);
    var sum = last.length <= 12 && !last.contains(_space) ? 4 : 0;
    sum += 5 * amounts.where((s) => starts.any((i) => i > s.start && i < s.end)).length;
    // Words that would have to go are worse than all that.
    if (lines != null && metrics.length > lines) sum += 1000;
    for (final (i, start) in starts.take(metrics.length - 1).indexed) {
      if (!_mayEnd.hasMatch(set.substring(start - 1, start + 1))) sum += 100;
      // A short line that ends with a comma looks as if it were meant so.
      if (metrics[i].width < width * 0.45) sum += _pause.hasMatch(set.substring(0, start)) ? 2 : 6;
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
  return lines == null ? best : cutToWord(best, lines, (s) => TextSpan(style: style, children: [_spans(s, style)]), scaler, width);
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
