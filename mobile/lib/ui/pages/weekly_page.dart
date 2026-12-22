import 'package:material_ui/material_ui.dart';

/// The week's revision.
class WeeklyPage extends StatelessWidget {
  const WeeklyPage({required this.edition, super.key});

  final String edition;

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
