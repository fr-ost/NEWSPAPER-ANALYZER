import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// A number that stands like the one in a [Bubble] of the same size, but is
/// nothing to fill in: bare, or ringed with the pen as the one it is about.
class BareNumber extends StatelessWidget {
  const BareNumber(this.number, {required this.size, required this.color, this.ringed = false, super.key});

  final String number;
  final double size;
  final Color color;
  final bool ringed;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _NumberPainter(number, color, ringed: ringed),
  );
}

class _NumberPainter extends CustomPainter {
  const _NumberPainter(this.number, this.color, {required this.ringed});

  final String number;
  final Color color;
  final bool ringed;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    if (ringed) {
      canvas.drawCircle(
        Offset(r, r),
        r - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color,
      );
    }
    final painter = TextPainter(
      text: TextSpan(
        text: number,
        style: Type.bubble.copyWith(fontSize: r * (number.length > 1 ? 0.92 : 1.06), color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // As in a Bubble: the ink is centred, not the line.
    final line = painter.computeLineMetrics().first;
    painter
      ..paint(canvas, Offset(r - painter.width / 2, r - painter.height / 2 + (line.descent - line.ascent * 0.18) * 0.35))
      ..dispose();
  }

  @override
  bool shouldRepaint(_NumberPainter old) => old.number != number || old.color != color || old.ringed != ringed;
}
