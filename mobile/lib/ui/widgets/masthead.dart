import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../theme.dart';
import 'paper.dart';

/// The paper's name over its double rule.
class Masthead extends StatelessWidget {
  const Masthead({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Nameplate(), SizedBox(height: 3), DoubleRule()]),
  );
}

/// The paper's name and, small at the end of its line, what it is; below it
/// where the two have no room beside each other.
class Nameplate extends StatelessWidget {
  const Nameplate({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 12,
        children: [
          Text(S.appName, style: Type.nameplate.copyWith(color: context.palette.green)),
          // Its letters stand on the name's line.
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(S.appLine, style: Type.meta.copyWith(color: context.palette.ink3)),
          ),
        ],
      ),
    ),
  );
}
