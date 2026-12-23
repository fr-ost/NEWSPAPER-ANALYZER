import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../theme.dart';
import 'paper.dart';

/// The paper's name over its double rule.
class Masthead extends StatelessWidget {
  const Masthead({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: gutter),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.centerLeft,
          child: Semantics(
            header: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(S.appLine, style: Type.nameplate.copyWith(color: context.palette.green)),
            ),
          ),
        ),
        const DoubleRule(),
      ],
    ),
  );
}
