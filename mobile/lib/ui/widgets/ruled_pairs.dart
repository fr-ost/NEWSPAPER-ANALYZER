import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/outside.dart';
import '../theme.dart';
import 'paper.dart';

/// Short names in two columns, each over a hairline; in one column when the
/// text is large. A name with an address is a link.
class RuledPairs extends StatelessWidget {
  const RuledPairs(this.names, {super.key});

  final List<(String, Uri?)> names;

  @override
  Widget build(BuildContext context) {
    final across = largeText(context) ? 1 : 2;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: gutter),
      child: Column(
        children: [
          for (var i = 0; i < names.length; i += across)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = i; j < i + across; j++) ...[if (j > i) const SizedBox(width: 20), Expanded(child: j < names.length ? _cell(context, names[j]) : const SizedBox.shrink())],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, (String, Uri?) cell) {
    final p = context.palette;
    final (name, link) = cell;
    final words = Container(
      constraints: const BoxConstraints(minHeight: 48),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Text(
        name,
        style: link == null ? Type.headlineSmall.copyWith(color: p.ink) : Type.button.copyWith(color: p.green),
      ),
    );
    return link == null
        ? words
        : Semantics(
            container: true,
            link: true,
            child: Pressable(onTap: () => unawaited(openLink(context, link)), child: words),
          );
  }
}
