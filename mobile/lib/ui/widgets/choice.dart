/// Choosing one of a few: bubbles, of which one is filled, in a row on the
/// page or in a sheet.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/strings.dart';
import '../../data/settings.dart';
import '../theme.dart';
import 'bubble.dart';
import 'paper.dart';

/// The [options] side by side, each with a small bubble; the row scrolls if
/// they don't fit. For what a page shows: a subject, a kind of quiz.
class ChoiceRow<T extends Object> extends StatelessWidget {
  const ChoiceRow({required this.options, required this.selected, required this.onSelect, this.restorationId, super.key});

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;

  /// Keeps the row's place when the phone ends the app.
  final String? restorationId;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      restorationId: restorationId,
      padding: const EdgeInsets.symmetric(horizontal: gutter - 8),
      child: Row(
        children: [
          for (final (value, words) in options)
            Builder(
              builder: (context) => Semantics(
                selected: value == selected,
                inMutuallyExclusiveGroup: true,
                button: true,
                label: words,
                onTap: () => onSelect(value),
                child: ExcludeSemantics(
                  child: Pressable(
                    onTap: () {
                      onSelect(value);
                      // One that is half out of sight comes into it. Only the
                      // row moves, not the page it is on.
                      final row = Scrollable.of(context).position, duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200);
                      unawaited(row.ensureVisible(context.findRenderObject()!, alignment: 0.5, duration: duration));
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          Bubble('', size: 16, mark: value == selected ? Mark.filled : Mark.empty),
                          const SizedBox(width: 7),
                          Text(
                            words,
                            style: value == selected ? Type.metaStrong.copyWith(color: p.ink) : Type.meta.copyWith(color: p.ink2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for one of [options], each with its words. Null when the reader went
/// back.
Future<T?> chooseOne<T extends Object>(BuildContext context, {required String title, required List<(T, String)> options, required T selected}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  barrierLabel: S.btnClose,
  builder: (context) {
    final p = context.palette;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            BlockHead(title, padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 8), sheet: true),
            for (final (i, (value, words)) in options.indexed)
              MergeSemantics(
                child: Semantics(
                  selected: value == selected,
                  inMutuallyExclusiveGroup: true,
                  button: true,
                  child: Pressable(
                    onTap: () => Navigator.pop(context, value),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 56),
                      decoration: BoxDecoration(
                        border: i == 0 ? null : Border(top: BorderSide(color: p.rule)),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
                      child: Row(
                        children: [
                          Bubble('', size: 22, mark: value == selected ? Mark.filled : Mark.empty),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Text(words, style: Type.ui.copyWith(color: p.ink)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  },
);

/// The size of the text, for the whole app. It changes at once, also on the
/// page behind the sheet.
Future<void> showTextSize(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  barrierLabel: S.btnClose,
  // The page behind is what the reader wants to look at.
  barrierColor: Colors.transparent,
  builder: (context) => const SafeArea(child: SingleChildScrollView(child: TextSizeChooser(sheet: true))),
);

/// The sizes on offer as five bubbles, over a line of text in the size chosen.
class TextSizeChooser extends StatelessWidget {
  const TextSizeChooser({this.sheet = false, super.key});

  /// It is a sheet by itself.
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<Settings>();
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BlockHead(S.storyTextSize, padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 4), sheet: sheet),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final (i, size) in Settings.textSizes.indexed)
                Semantics(
                  selected: size == settings.textSize,
                  inMutuallyExclusiveGroup: true,
                  button: true,
                  label: S.setTextSizes[i],
                  onTap: () => settings.textSize = size,
                  child: ExcludeSemantics(
                    child: InkResponse(
                      onTap: () => settings.textSize = size,
                      radius: 32,
                      child: SizedBox(
                        width: 56,
                        height: 64,
                        // From small to large, whatever size is chosen now.
                        child: Center(
                          child: Bubble('ক', size: 24 + i * 5.0, grows: false, mark: size == settings.textSize ? Mark.filled : Mark.empty),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 20),
            child: Text(
              S.setTextSample,
              textAlign: TextAlign.center,
              style: Type.body.copyWith(color: p.ink),
            ),
          ),
        ],
      ),
    );
  }
}
