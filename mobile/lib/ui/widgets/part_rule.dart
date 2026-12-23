import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// The thick rule of a [PartHead], for a new part that needs no name.
class PartRule extends StatelessWidget {
  const PartRule({this.above = 0, super.key});

  final double above;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(gutter, above, gutter, 0),
    child: Container(height: 3, color: context.palette.ink),
  );
}
