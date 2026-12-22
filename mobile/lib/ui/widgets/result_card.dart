import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/sync.dart';
import '../../domain/quiz.dart';
import '../../domain/revision.dart';
import '../../services/outside.dart';
import '../../services/share.dart';
import '../theme.dart';
import 'bubble.dart';
import 'paper.dart';
import 'quiz_result.dart';
import 'story.dart';

/// Sends the result as a picture of 1080 by 1350.
Future<void> shareResult(BuildContext context, Quiz quiz) async {
  final library = context.read<Library>(), info = context.read<Sync>().info;
  final score = scoreOf(library, quiz), answers = library.answers(quiz.id);
  var right = [for (final q in quiz.questions) answers[q.id] == q.answer];
  // Another question has come into the edition: the picture shows the result
  // as it was, but can't say any more which ones were right.
  if (right.length != score.total || right.where((r) => r).length != score.right) right = [for (var i = 0; i < score.total; i++) i < score.right];
  try {
    final png = await _draw(context, ResultCard(quiz: quiz, score: score, right: right));
    await sharePicture(png, name: 'bcs-${quiz.id.replaceFirst(':', '-')}.png', text: resultText(quiz, score, info));
  } on Object catch (e, stack) {
    FlutterError.reportError(FlutterErrorDetails(exception: e, stack: stack, context: ErrorDescription('while a result was shared')));
    if (context.mounted) say(context, S.errShare);
  }
}

final _light = appTheme(Brightness.light);

/// Paints [card] beside the screen, always by day and at the common size of
/// text, whatever the reader has chosen.
Future<Uint8List> _draw(BuildContext context, Widget card) async {
  final key = GlobalKey();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -2 * ResultCard.size.width,
      top: 0,
      width: ResultCard.size.width,
      height: ResultCard.size.height,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          key: key,
          child: MediaQuery(
            data: const MediaQueryData(size: ResultCard.size),
            child: Theme(data: _light, child: card),
          ),
        ),
      ),
    ),
  );
  Overlay.of(context).insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 3);
    try {
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    entry
      ..remove()
      ..dispose();
  }
}

/// A result to show to friends. It has a bubble for each question, filled
/// when it was answered rightly, but not the letters: they would give the
/// answers away.
class ResultCard extends StatelessWidget {
  const ResultCard({required this.quiz, required this.score, required this.right, super.key});

  static const size = Size(360, 450);

  final Quiz quiz;
  final Score score;

  /// Which questions were answered rightly, in the sheet's order.
  final List<bool> right;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (kind, date) = switch (quiz.kind) {
      QuizKind.daily => (S.pracDaily, bnDate(_day)),
      QuizKind.weekly => (S.pracWeekly, bnDate(_day)),
      QuizKind.monthly => (S.pracMonthly, bnMonthYear(_day)),
    };
    final small = Type.ui.copyWith(color: p.ink2);
    return Material(
      color: p.paper,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(S.appLine, style: Type.title.copyWith(color: p.green)),
                const SizedBox(height: 4),
                const DoubleRule(),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(date, style: small),
                    Text('$kind ${S.tabPractice}', style: small),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              // The figures have some room of their own at the left.
              padding: const EdgeInsets.only(left: gutter - 7, right: gutter),
              child: Row(
                children: [
                  Flexible(
                    child: FittedBox(fit: BoxFit.scaleDown, child: NumeralBox(bnDigits(score.right), size: 168)),
                  ),
                  const SizedBox(width: 18),
                  // One under the other, whatever their length.
                  Text(S.resScore(score.total, score.right).replaceFirst('মধ্যে ', 'মধ্যে\n'), style: Type.title.copyWith(color: p.ink)),
                ],
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: p.sheet,
              border: Border.symmetric(horizontal: BorderSide(color: p.print)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 16),
            child: _Bubbles(right),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 18),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(S.shareCardFooter, style: Type.meta.copyWith(color: p.ink3)),
            ),
          ),
        ],
      ),
    );
  }

  /// The edition's day, or the first of the month.
  DateTime get _day => quiz.kind == QuizKind.monthly ? monthDate(quiz.key) : parseDay(quiz.key.substring(0, 10))!;
}

/// The sheet without its letters, in rows of the same length: up to ten
/// questions to a row, or twenty small ones when there are many.
class _Bubbles extends StatelessWidget {
  const _Bubbles(this.right);

  final List<bool> right;

  static const _width = 320.0;

  @override
  Widget build(BuildContext context) {
    final many = right.length > 40, rows = (right.length / (many ? 20 : 10)).ceil(), row = (right.length / rows).ceil();
    // More rows mustn't push the figures out.
    final size = many ? 12.0 : [48.0, _width / row - 6, 120 / rows - 10].reduce(math.min);
    final gap = row < 5 ? 20.0 : (_width - row * size) / (row - 1);
    return Wrap(
      spacing: gap,
      runSpacing: many ? gap : 10,
      children: [for (final (i, r) in right.indexed) Bubble(many ? '' : bnDigits(i + 1), size: size, mark: r ? Mark.filled : Mark.empty)],
    );
  }
}
