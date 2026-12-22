/// The pieces every page is set from: rules, headings, rows, bars, buttons.
library;

import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/semantics.dart' show FocusSemanticEvent;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../core/figures.dart';
import '../../core/strings.dart';
import '../theme.dart';
import 'bubble.dart';

/// True when the reader's text is so large that things which stand side by
/// side should go under each other.
bool largeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(13) > 13 * 1.3;

/// [text] as it is set: an amount stays on one line with its unit, unless it
/// would take up a line of its own.
String setText(BuildContext context, String text) => largeText(context) ? text : unbroken(text, figureSpans(text));

/// The same for a headline, which also doesn't leave a short word alone on its
/// last line.
String setHeadline(BuildContext context, String text) {
  final set = setText(context, text), at = set.lastIndexOf(' ');
  return at < 0 || set.length - at > 13 || largeText(context) ? set : set.replaceRange(at, at + 1, '\u00A0');
}

/// Room at the end of a page that scrolls, clear of the phone's own bar.
double pageEnd(BuildContext context) => MediaQuery.paddingOf(context).bottom + 28;

/// Ends a [page] above the phone's three buttons. From Android 15 on the app
/// reaches below them, and its words would run on between them; before that
/// the phone keeps them apart. Under the thin line for gestures a page goes on
/// to the edge.
class AboveButtons extends StatelessWidget {
  const AboveButtons({required this.page, super.key});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final buttons = media.padding.bottom >= 40 ? media.padding.bottom : 0.0;
    return ColoredBox(
      color: context.palette.paper,
      child: Padding(
        padding: EdgeInsets.only(bottom: buttons),
        child: MediaQuery(
          data: buttons == 0 ? media : media.removePadding(removeBottom: true).copyWith(size: Size(media.size.width, media.size.height - buttons)),
          child: page,
        ),
      ),
    );
  }
}

/// Something that TalkBack reads when its turn comes. Loose texts melt into
/// the list or the page around them, and are read before all that stands by
/// itself above them, such as a button.
class Said extends StatelessWidget {
  const Said({required this.child, this.padding = EdgeInsets.zero, this.whole = true, super.key});

  final Widget child;
  final EdgeInsets padding;

  /// All of it in one breath, or each part by itself.
  final bool whole;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: !whole,
    child: Padding(padding: padding, child: child),
  );
}

/// Takes TalkBack along to the part of the page with this [key], once the page
/// is built again. It stood on a button that goes away, and would lose its
/// place.
void takeAlong(GlobalKey key) => WidgetsBinding.instance.addPostFrameCallback((_) => key.currentContext?.findRenderObject()?.sendSemanticsEvent(const FocusSemanticEvent()));

/// A page that a keyboard moves from the start. Page Down looks for what it can
/// move from where the focus is, and at first that is above the page, where
/// nobody knows its [scroll]. In a [text] the arrows move it too: they would
/// lead from link to link, over all that stands between.
class PageKeys extends StatelessWidget {
  const PageKeys({required this.scroll, required this.child, this.text = false, super.key});

  final ScrollController scroll;
  final Widget child;
  final bool text;

  static const _arrows = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.arrowDown): ScrollIntent(direction: AxisDirection.down),
    SingleActivator(LogicalKeyboardKey.arrowUp): ScrollIntent(direction: AxisDirection.up),
  };

  @override
  Widget build(BuildContext context) => PrimaryScrollController(
    controller: scroll,
    child: Shortcuts(
      shortcuts: text ? _arrows : const {},
      // Or the page's name and all loose texts would melt into this for
      // TalkBack.
      includeSemantics: false,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          // At the top, where the arrows go on to what comes first.
          const Positioned(left: 0, top: 0, right: 0, child: Focus(autofocus: true, skipTraversal: true, includeSemantics: false, child: SizedBox.shrink())),
        ],
      ),
    ),
  );
}

/// The double line under a newspaper's name.
class DoubleRule extends StatelessWidget {
  const DoubleRule({super.key});

  @override
  Widget build(BuildContext context) {
    final ink = context.palette.ink;
    return SizedBox(
      height: 6,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(height: 3, color: ink),
          Container(height: 1, color: ink),
        ],
      ),
    );
  }
}

/// The day of the month, or a score, at the size of a front page. It is a
/// picture more than a text, so it keeps its size.
class NumeralBox extends StatelessWidget {
  const NumeralBox(this.text, {this.size = 72, this.semanticLabel, super.key});

  final String text;
  final double size;
  final String? semanticLabel;

  static final _others = RegExp('[^০-৯0-9.,%/−-]');

  @override
  Widget build(BuildContext context) {
    assert(!text.contains(_others), 'its typeface has no letters: $text');
    return SizedBox(
      height: size * 0.8,
      child: OverflowBox(
        fit: OverflowBoxFit.deferToChild,
        maxHeight: size * 1.2,
        child: Text(
          text,
          semanticsLabel: semanticLabel,
          maxLines: 1,
          softWrap: false,
          textScaler: TextScaler.noScaling,
          style: Type.numeral.copyWith(fontSize: size, color: context.palette.ink),
        ),
      ),
    );
  }
}

/// The heading of a part of a story, and beside it where the part comes from.
class SectionHead extends StatelessWidget {
  const SectionHead(this.label, {this.note = '', this.noteColor, super.key});

  final String label;
  final String note;
  final Color? noteColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              child: Text(label, style: Type.label.copyWith(color: p.green)),
            ),
            if (note.isNotEmpty) Text(note, style: Type.meta.copyWith(color: noteColor ?? p.ink3)),
          ],
        ),
      ),
    );
  }
}

/// A ruled row that can be pressed, with a [bubble] in the left column.
class BubbleRow extends StatelessWidget {
  const BubbleRow({required this.bubble, required this.child, this.onTap, this.rule = true, this.padding = const EdgeInsets.fromLTRB(gutter, 14, gutter, 15), super.key});

  final Bubble bubble;
  final Widget child;
  final VoidCallback? onTap;

  /// The hairline under it.
  final bool rule;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: bubbleColumn),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Padding(padding: const EdgeInsets.only(right: 10), child: bubble),
          ),
        ),
        Expanded(child: child),
      ],
    );
    return Pressable(
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: rule ? Border(bottom: BorderSide(color: context.palette.rule)) : null,
        ),
        child: Padding(padding: padding, child: row),
      ),
    );
  }
}

/// Something to press, with the ripple over the page itself.
class Pressable extends StatelessWidget {
  const Pressable({required this.child, this.onTap, this.onLongPress, this.color, super.key});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  @override
  Widget build(BuildContext context) => Material(
    type: color == null ? MaterialType.transparency : MaterialType.canvas,
    color: color,
    child: InkWell(onTap: onTap, onLongPress: onLongPress, child: child),
  );
}

/// The one button a page is about.
class MainButton extends StatelessWidget {
  const MainButton(this.label, {required this.onPressed, this.icon, this.focusNode, super.key});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: icon == null
        ? FilledButton(
            onPressed: onPressed,
            focusNode: focusNode,
            child: Text(label, textAlign: TextAlign.center),
          )
        : FilledButton.icon(
            onPressed: onPressed,
            focusNode: focusNode,
            icon: Icon(icon, size: 20),
            label: Text(label, textAlign: TextAlign.center),
          ),
  );
}

/// A quiet action in a page's own line: an icon and a word. Its own margin is
/// 12, so a row of them starts at [gutter] - 12 to line up with the text.
class QuietButton extends StatelessWidget {
  const QuietButton(this.label, {required this.icon, required this.onPressed, super.key});

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(onPressed: onPressed, icon: Icon(icon, size: 20, applyTextScaling: true), label: Text(label));
}

/// The bar of a page that opens over the tabs: a way back at the left, what
/// it is in the middle, at most two actions at the right.
class TopBar extends StatelessWidget implements PreferredSizeWidget {
  const TopBar({this.title = '', this.middle, this.actions = const [], this.close = false, this.onLeave, super.key});

  final String title;

  /// In place of the [title]: the reader's row of bubbles.
  final Widget? middle;
  final List<Widget> actions;

  /// A cross for a task that is left, an arrow for a page that is gone back
  /// from.
  final bool close;
  final VoidCallback? onLeave;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.paper,
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                IconButton(onPressed: onLeave ?? () => Navigator.maybePop(context), icon: Icon(close ? Icons.close : Icons.arrow_back), tooltip: close ? S.btnClose : S.btnBack),
                Expanded(
                  child:
                      middle ??
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Semantics(
                          header: true,
                          namesRoute: true,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                            style: Type.headline.copyWith(color: p.ink),
                          ),
                        ),
                      ),
                ),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The name of a tab's page, with a small word beside it.
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {this.note = '', super.key});

  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 8),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: Type.title.copyWith(color: p.ink)),
            ),
            if (note.isNotEmpty) Text(note, style: Type.meta.copyWith(color: p.ink2)),
          ],
        ),
      ),
    );
  }
}

/// The heading of a block on a page.
class BlockHead extends StatelessWidget {
  const BlockHead(this.title, {this.note = '', this.padding = const EdgeInsets.fromLTRB(gutter, 26, gutter, 10), this.sheet = false, super.key});

  final String title;
  final String note;
  final EdgeInsets padding;

  /// It is the name of a sheet, which TalkBack says when that opens.
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: padding,
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              namesRoute: sheet,
              child: Text(title, style: Type.heading.copyWith(color: p.ink)),
            ),
            if (note.isNotEmpty) Text(note, style: Type.meta.copyWith(color: p.ink2)),
          ],
        ),
      ),
    );
  }
}

/// Where a new part of a long list begins, such as a month: a thick rule and
/// its name.
class PartHead extends StatelessWidget {
  const PartHead(this.title, {this.note = '', super.key});

  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      // Opaque, so that a list can pass under one that stays in place.
      color: p.paper,
      padding: const EdgeInsets.symmetric(horizontal: gutter),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: p.ink, width: 3),
            bottom: BorderSide(color: p.rule),
          ),
        ),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: Type.label.copyWith(color: p.ink)),
            ),
            if (note.isNotEmpty) Text(note, style: Type.meta.copyWith(color: p.ink2)),
          ],
        ),
      ),
    );
  }
}

/// A pale band across the page that says how things stand.
class StatusBand extends StatelessWidget {
  const StatusBand(this.text, {this.action, this.onAction, super.key});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final line = Text(text, style: Type.meta.copyWith(color: p.ink2));
    final button = action == null
        ? null
        : TextButton(
            onPressed: onAction,
            child: Text(action!, style: Type.metaStrong),
          );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.tint,
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: button == null
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
              child: line,
            )
          : largeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 0), child: line),
                Padding(
                  padding: const EdgeInsets.only(left: gutter - 12),
                  child: button,
                ),
              ],
            )
          : Padding(
              padding: const EdgeInsets.only(left: gutter, right: gutter - 12),
              child: Row(
                children: [
                  // Two lines don't touch the rules.
                  Expanded(
                    child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: line),
                  ),
                  button,
                ],
              ),
            ),
    );
  }
}

/// A page, or a part of one, that has nothing to show: what that means and
/// what to do about it.
class EmptyNote extends StatelessWidget {
  const EmptyNote({required this.title, this.body = '', this.action, this.onAction, super.key});

  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 36, gutter, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Type.heading.copyWith(color: p.ink)),
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(body, style: Type.excerpt.copyWith(color: p.ink2)),
            ),
          if (action != null)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: OutlinedButton(onPressed: onAction, child: Text(action!)),
            ),
        ],
      ),
    );
  }
}

/// A row of a settings page or a list of links.
class ListRow extends StatelessWidget {
  const ListRow(this.title, {this.note = '', this.icon, this.trailing, this.onTap, this.onLongPress, this.button = true, super.key});

  final String title;
  final String note;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// What TalkBack calls it if it can be pressed. A row around a switch leaves
  /// that to the switch.
  final bool button;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: button && onTap != null,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 8),
          child: Row(
            children: [
              if (icon != null)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Icon(icon, size: 22, color: p.ink2),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: Type.ui.copyWith(color: p.ink)),
                    if (note.isNotEmpty) Text(note, style: Type.meta.copyWith(color: p.ink3)),
                  ],
                ),
              ),
              if (trailing != null) Padding(padding: const EdgeInsets.only(left: 12), child: trailing),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row that turns something on and off, wherever it is pressed.
class SwitchRow extends StatelessWidget {
  const SwitchRow(this.title, {required this.value, required this.onChanged, this.note = '', super.key});

  final String title;
  final String note;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListRow(
      title,
      note: note,
      button: false,
      onTap: () => onChanged(!value),
      trailing: ExcludeFocus(
        child: Switch(value: value, onChanged: onChanged),
      ),
    ),
  );
}
