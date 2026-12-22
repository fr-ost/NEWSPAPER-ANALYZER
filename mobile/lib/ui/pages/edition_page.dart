import 'package:material_ui/material_ui.dart';

/// An older edition, set like the front page.
class EditionPage extends StatelessWidget {
  const EditionPage({required this.edition, super.key});

  final String edition;

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
