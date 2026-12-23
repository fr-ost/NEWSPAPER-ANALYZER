import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// How a bubble looks.
enum Mark {
  /// Printed, not filled in.
  empty,

  /// Filled in with the pen: chosen, read, done.
  filled,

  /// Printed, and ringed in green: the right answer that wasn't chosen.
  right,
}

/// A bubble of the answer sheet. Filling it scribbles over the circle, as a
/// candidate does in the exam hall; one that is already filled when first
/// shown is simply solid. What it means must also be said in words, by
/// [semanticLabel] or by the row around it.
class Bubble extends StatefulWidget {
  const Bubble(this.label, {this.mark = Mark.empty, this.size = 28, this.grows = true, this.semanticLabel, super.key});

  /// The printed letter or number; empty for a small one that only counts.
  final String label;
  final Mark mark;
  final double size;

  /// It grows with the reader's text size; not on the answer sheet, whose
  /// four must stay side by side.
  final bool grows;
  final String? semanticLabel;

  /// The width a bubble of [size] takes with the reader's text size: it grows
  /// with the text up to a third.
  static double scaled(BuildContext context, double size) => size * (MediaQuery.textScalerOf(context).scale(13) / 13).clamp(1.0, 1.3);

  @override
  State<Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<Bubble> with SingleTickerProviderStateMixin {
  late final _fill = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: widget.mark == Mark.filled ? 1 : 0);
  late final _eased = CurvedAnimation(parent: _fill, curve: Curves.easeOutCubic);

  @override
  void didUpdateWidget(Bubble old) {
    super.didUpdateWidget(old);
    final was = old.mark == Mark.filled, now = widget.mark == Mark.filled;
    // A recycled row that shows another bubble doesn't scribble.
    if (was == now && old.label == widget.label) return;
    if (!now) {
      _fill.value = 0;
    } else if (old.label != widget.label || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _fill.value = 1;
    } else {
      _fill.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _eased.dispose();
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final right = widget.mark == Mark.right;
    final painted = RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.grows ? Bubble.scaled(context, widget.size) : widget.size),
        painter: _BubblePainter(fill: _eased, label: widget.label, ring: right ? p.green : p.print, thickness: right ? 2 : 1.5, letter: right ? p.green : p.ink2, ink: p.ink, onInk: p.onInk),
      ),
    );
    final label = widget.semanticLabel;
    return label == null
        ? ExcludeSemantics(child: painted)
        : Semantics(
            label: label,
            child: ExcludeSemantics(child: painted),
          );
  }
}

class _BubblePainter extends CustomPainter {
  _BubblePainter({required this.fill, required this.label, required this.ring, required this.thickness, required this.letter, required this.ink, required this.onInk}) : super(repaint: fill);

  final Animation<double> fill;
  final String label;
  final Color ring;
  final double thickness;
  final Color letter;
  final Color ink;
  final Color onInk;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final c = Offset(r, r);
    final t = fill.value;
    if (t < 1) {
      final stroke = math.min(thickness, r * 0.3);
      canvas.drawCircle(
        c,
        r - stroke / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = ring,
      );
      _letter(canvas, c, r, letter);
    }
    if (t <= 0) return;
    if (t < 1) {
      canvas
        ..save()
        ..clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)))
        ..translate(r, r)
        ..rotate(-math.pi / 5)
        ..translate(-r, -r);
      final metric = _scribble(c, r).computeMetrics().first;
      canvas
        ..drawPath(
          metric.extractPath(0, metric.length * math.min(1, t / 0.75)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = r * 0.36
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = ink,
        )
        ..restore();
    }
    // The disc closes over the strokes, so that nothing jumps at the end.
    final close = ((t - 0.6) / 0.4).clamp(0.0, 1.0);
    if (close > 0) canvas.drawCircle(c, r, Paint()..color = ink.withValues(alpha: close));
    if (t > 0.72) _letter(canvas, c, r, onInk);
  }

  /// A quick zigzag from the top left, the way a bubble is really filled.
  Path _scribble(Offset c, double r) {
    const passes = 6;
    final path = Path();
    for (var i = 0; i <= passes; i++) {
      final y = c.dy - r + 2 * r * i / passes;
      final half = math.sqrt(math.max(0, r * r - (y - c.dy) * (y - c.dy)));
      final x = c.dx + (i.isEven ? -1 : 1) * (half * 0.92);
      final wobble = r * 0.10 * math.sin(i * 2.3);
      i == 0 ? path.moveTo(x - r * 0.2, y + wobble) : path.lineTo(x, y + wobble);
    }
    return path;
  }

  void _letter(Canvas canvas, Offset c, double r, Color color) {
    if (label.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: Type.bubble.copyWith(fontSize: r * (label.length > 1 ? 0.92 : 1.06), color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Centre the ink, not the line box: Anek's box is taller above the letter.
    final box = painter.computeLineMetrics().first;
    final dy = c.dy - painter.height / 2 + (box.descent - box.ascent * 0.18) * 0.35;
    painter
      ..paint(canvas, Offset(c.dx - painter.width / 2, dy))
      ..dispose();
  }

  @override
  bool shouldRepaint(_BubblePainter old) => old.label != label || old.ring != ring || old.thickness != thickness || old.letter != letter || old.ink != ink || old.onInk != onInk || old.fill != fill;
}
