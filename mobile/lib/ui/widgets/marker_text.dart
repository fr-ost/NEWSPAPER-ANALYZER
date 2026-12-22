import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/figures.dart';
import '../theme.dart';
import 'paper.dart' show largeText, setText;

/// Text with a highlighter stroke behind its figures, or behind [spans]. The
/// strokes are drawn under an ordinary [Text], so selecting, copying and
/// TalkBack work as anywhere else.
class MarkerText extends StatelessWidget {
  const MarkerText(this.text, {this.style, this.spans, this.maxLines, super.key});

  final String text;
  final TextStyle? style;

  /// What to mark; the figures unless given (the words of a search).
  final List<Span>? spans;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // The strokes are measured apart from the text, so both need the weight a
    // phone set to bold text asks for.
    final bold = MediaQuery.boldTextOf(context) ? FontWeight.bold : null;
    final effective = DefaultTextStyle.of(context).style.merge(style ?? Type.body).copyWith(color: style?.color ?? p.ink, fontWeight: bold);
    final marked = spans ?? figureSpans(text);
    final shown = spans == null
        ? largeText(context)
              ? text
              : unbroken(text, marked)
        // The words of a search stand where they were found.
        : marked.isEmpty
        ? setText(context, text)
        : text;
    final child = Text(shown, style: effective, maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis);
    if (marked.isEmpty) return child;
    return CustomPaint(
      painter: _MarkerPainter(text: shown, style: effective, spans: marked, color: p.marker, scaler: MediaQuery.textScalerOf(context), maxLines: maxLines),
      child: child,
    );
  }
}

class _MarkerPainter extends CustomPainter {
  _MarkerPainter({required this.text, required this.style, required this.spans, required this.color, required this.scaler, required this.maxLines});

  final String text;
  final TextStyle style;
  final List<Span> spans;
  final Color color;
  final TextScaler scaler;
  final int? maxLines;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
    )..layout(maxWidth: size.width);
    final em = scaler.scale(style.fontSize!);
    final lines = painter.computeLineMetrics();
    final paint = Paint()..color = color;
    for (final s in spans) {
      for (final box in painter.getBoxesForSelection(TextSelection(baseOffset: s.start, extentOffset: s.end))) {
        final line = lines.where((l) => l.baseline > box.top && l.baseline <= box.bottom).firstOrNull;
        if (line == null) continue;
        // The space at which a line breaks isn't marked.
        final right = math.min(box.right, line.left + line.width);
        if (right <= box.left) continue;
        // From just over the letters' head line to just under them, with the
        // slanted ends a felt tip leaves.
        final top = line.baseline - em * 0.80, bottom = line.baseline + em * 0.22;
        canvas.drawPath(
          Path()
            ..moveTo(box.left - 2, bottom)
            ..lineTo(box.left - 0.5, top)
            ..lineTo(right + 2.5, top)
            ..lineTo(right + 1, bottom)
            ..close(),
          paint,
        );
      }
    }
    painter.dispose();
  }

  @override
  bool shouldRepaint(_MarkerPainter old) => old.text != text || old.style != style || old.color != color || old.scaler != scaler || old.maxLines != maxLines || !identical(old.spans, spans);
}
