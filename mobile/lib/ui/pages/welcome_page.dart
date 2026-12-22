import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../domain/quiz.dart';
import '../../services/notices.dart';
import '../theme.dart';
import '../widgets/bubble.dart';
import '../widgets/masthead.dart';
import '../widgets/paper.dart';

/// The first start: what the app is, what it is not, and the question about
/// notifications. It is set like the front page that comes after it.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  static const _lines = [S.onb1, S.onb2, S.onb3];

  /// The bubbles filled so far, and the pen that goes from one to the next.
  int _filled = 0;
  Timer? _pen;

  /// The phone wants the reader's word before a notification may show. Null
  /// until it has said so.
  bool? _asks;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
    // The reader sees them empty first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pen = Timer.periodic(const Duration(milliseconds: 320), _fill);
    });
  }

  @override
  void dispose() {
    _pen?.cancel();
    super.dispose();
  }

  void _fill(Timer pen) {
    setState(() => _filled++);
    if (_filled == _lines.length) pen.cancel();
  }

  Future<void> _look() async {
    var allowed = false;
    try {
      allowed = await context.read<Notices>().allowed().timeout(const Duration(seconds: 2));
    } on Object {
      // No answer: then the reader is asked. Nobody may be stuck here.
    }
    if (mounted) setState(() => _asks = !allowed);
  }

  void _start() => context.read<Settings>().leaveWelcome(isoDay(context.read<Library>().date));

  Future<void> _allow() async {
    // The phone's question takes a moment to appear.
    if (_asking) return;
    _asking = true;
    final settings = context.read<Settings>(), library = context.read<Library>();
    try {
      await context.read<Notices>().allow();
    } on Object {
      // The front page says how things stand.
    }
    settings.leaveWelcome(isoDay(library.date));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final filled = MediaQuery.disableAnimationsOf(context) ? _lines.length : _filled;
    Bubble bubble(int i, double size) => Bubble(optionLetters[i], size: size, mark: i < filled ? Mark.filled : Mark.empty);

    // Why to press the button: right over it where there is room, else at the
    // end of the page.
    final why = Text(S.onbNotifAsk, style: Type.ui.copyWith(color: p.ink));
    final roomy = size.height >= 700 && !largeText(context);

    // Held sideways, a phone is too low for two buttons one over the other.
    final wide = size.width >= 560;
    final asks = _asks ?? true;
    final main = MainButton(asks ? S.onbAllow : S.onbStart, onPressed: asks ? _allow : _start);
    final skip = TextButton(onPressed: _start, child: const Text(S.onbSkip));
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          restorationId: 'welcome',
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Masthead(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bubble(0, 30),
                        const SizedBox(height: 8),
                        Text(_lines.first, style: Type.title.copyWith(color: p.ink)),
                      ],
                    ),
                  ),
                  // A tall phone has room to spare: the lines share it.
                  for (var i = 1; i < _lines.length; i++) ...[
                    const Spacer(),
                    Container(height: 1, color: p.rule),
                    const Spacer(),
                    BubbleRow(
                      bubble: bubble(i, 28),
                      rule: false,
                      child: Text(_lines[i], style: Type.headline.copyWith(color: p.ink)),
                    ),
                  ],
                  const Spacer(flex: 3),
                  // What the app is not stands next to the buttons.
                  Container(
                    decoration: BoxDecoration(
                      color: p.tint,
                      border: Border(top: BorderSide(color: p.rule)),
                    ),
                    padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(S.onbNotGov, style: Type.body.copyWith(color: p.ink)),
                        const SizedBox(height: 10),
                        Text(S.onbAi, style: Type.body.copyWith(color: p.ink)),
                        if (!roomy) ...[const SizedBox(height: 10), why],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: p.paper,
          border: Border(top: BorderSide(color: p.rule)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            // The quiet button brings room of its own.
            padding: EdgeInsets.fromLTRB(gutter, 10, gutter, asks && !wide ? 4 : 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (roomy) ...[why, const SizedBox(height: 8)],
                Visibility(
                  visible: _asks != null,
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: wide
                      ? Row(
                          children: [
                            if (asks) ...[skip, const SizedBox(width: 12)],
                            Expanded(child: main),
                          ],
                        )
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [main, if (asks) skip]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
