/// The way through an edition's stories: a row of dots in the bar over them,
/// and behind it a sheet with all headlines.
library;

import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../domain/quiz.dart';
import '../theme.dart';
import 'bubble.dart';
import 'headline.dart';
import 'paper.dart';
import 'quiz_state.dart';

/// A dot for each story, filled once it is read. The one on the screen is a
/// larger ring with its number, which moves along while the pages turn. All
/// of it is one button.
class StoryPager extends StatelessWidget {
  const StoryPager({required this.edition, required this.at, required this.pages, required this.onTap, super.key});

  final Edition edition;

  /// The place of the story on the screen, from 0.
  final int at;
  final PageController pages;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, library = context.watch<Library>();
    final read = [for (final s in edition.stories) library.isRead(edition.key, s.id)];
    return Center(
      child: Semantics(
        container: true,
        button: true,
        label: S.a11yPager(at + 1, read.length, read.where((r) => r).length),
        hint: S.a11yPagerHint,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            customBorder: const StadiumBorder(),
            child: Container(
              height: 48,
              constraints: const BoxConstraints(minWidth: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: RepaintBoundary(
                  // Only the story on the screen is ever seen being filled in.
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(edition.stories[at].id),
                    tween: Tween(end: read[at] ? 1 : 0),
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    builder: (_, fill, _) => CustomPaint(
                      size: Size(_DotsPainter.widthOf(read.length), _DotsPainter.large),
                      painter: _DotsPainter(pages: pages, at: at, fill: fill, read: read, palette: p),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter({required this.pages, required this.at, required this.fill, required this.read, required this.palette}) : super(repaint: pages);

  final PageController pages;
  final int at;
  final double fill;
  final List<bool> read;
  final Palette palette;

  static const _small = 9.0, _gap = 6.0, _stroke = 1.5;
  static const large = 19.0;

  /// The same while the pages turn: what one dot loses the next one gains.
  static double widthOf(int count) => count * _small + (count - 1) * _gap + large - _small;

  @override
  void paint(Canvas canvas, Size size) {
    final page = pages.hasClients && pages.position.hasContentDimensions ? pages.page! : at.toDouble();
    var x = 0.0;
    for (var i = 0; i < read.length; i++) {
      final near = (1 - (page - i).abs()).clamp(0.0, 1.0);
      final d = lerpDouble(_small, large, near)!;
      final c = Offset(x + d / 2, size.height / 2);
      final filled = i == at ? fill : (read[i] ? 1.0 : 0.0);
      canvas.drawCircle(
        c,
        (d - _stroke) / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..color = Color.lerp(read[i] ? palette.ink : palette.print, palette.ink, near)!,
      );
      if (filled > 0) canvas.drawCircle(c, d / 2 * filled, Paint()..color = palette.ink);
      if (near > 0.6) _number(canvas, c, 11 * near, bnDigits(i + 1), filled > 0.6 ? palette.onInk : palette.ink);
      x += d + _gap;
    }
  }

  void _number(Canvas canvas, Offset c, double size, String text, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: Type.bubble.copyWith(fontSize: size, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(canvas, c - Offset(painter.width / 2, painter.height / 2))
      ..dispose();
  }

  @override
  bool shouldRepaint(_DotsPainter old) => true;
}

/// All headlines of [edition], to go to one of them or to its quiz.
Future<void> showStories(BuildContext context, {required Edition edition, required String at, required ValueChanged<String> onStory, required ValueChanged<Quiz> onQuiz}) {
  // The story that is open may be too far down to be seen when the sheet opens.
  final here = GlobalKey();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final row = here.currentContext, box = row?.findRenderObject();
    if (row == null || RenderAbstractViewport.of(box).getOffsetToReveal(box!, 1).offset <= 0) return;
    unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
  });
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierLabel: S.btnClose,
    builder: (context) {
      final p = context.palette, library = context.watch<Library>();
      final quiz = Quiz.daily(edition), result = library.result(quiz?.id ?? '');
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              BlockHead(bnDate(edition.date), note: S.counts(edition.stories.length, edition.mcqs.length), padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 8), sheet: true),
              for (final (i, s) in edition.stories.indexed)
                _Entry(
                  key: s.id == at ? here : null,
                  bubble: Bubble(
                    bnDigits(i + 1),
                    size: 30,
                    mark: library.isRead(edition.key, s.id) ? Mark.filled : Mark.empty,
                    semanticLabel: library.isRead(edition.key, s.id) ? S.a11yRead(i + 1) : S.a11yUnread(i + 1),
                  ),
                  here: s.id == at,
                  onTap: () {
                    Navigator.pop(context);
                    onStory(s.id);
                  },
                  child: Headline(s.headline, style: Type.headlineSmall.copyWith(color: library.isRead(edition.key, s.id) && s.id != at ? p.ink2 : p.ink)),
                ),
              if (quiz != null)
                _Entry(
                  bubble: Bubble('?', size: 30, mark: result == null ? Mark.empty : Mark.filled),
                  onTap: () {
                    Navigator.pop(context);
                    onQuiz(quiz);
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(quizTitle(library, quiz), style: Type.headlineSmall.copyWith(color: p.ink)),
                      Text(result == null ? S.quizMeta(quiz.questions.length) : S.pracDone(result.right, result.total), style: Type.meta.copyWith(color: p.ink3)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// A row of the sheet, on a pale ground and with a bar of ink at its edge when
/// it is where the reader is.
class _Entry extends StatelessWidget {
  const _Entry({required this.bubble, required this.child, required this.onTap, this.here = false, super.key});

  final Bubble bubble;
  final Widget child;
  final VoidCallback onTap;
  final bool here;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: here,
    child: Container(
      decoration: BoxDecoration(
        color: here ? context.palette.tint : null,
        border: Border(top: BorderSide(color: context.palette.rule)),
      ),
      foregroundDecoration: here
          ? BoxDecoration(
              border: Border(left: BorderSide(color: context.palette.ink, width: 3)),
            )
          : null,
      child: BubbleRow(
        bubble: bubble,
        onTap: onTap,
        rule: false,
        // The first line stands level with the letter in the bubble.
        child: Padding(padding: const EdgeInsets.only(top: 3), child: child),
      ),
    ),
  );
}
