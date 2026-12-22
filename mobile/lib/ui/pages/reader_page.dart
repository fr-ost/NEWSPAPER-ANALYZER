import 'package:material_ui/material_ui.dart';

/// The stories of one edition, side by side to swipe through.
class ReaderPage extends StatelessWidget {
  const ReaderPage({required this.edition, this.story, super.key});

  final String edition;
  final String? story;

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
