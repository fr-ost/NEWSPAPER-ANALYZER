import 'package:material_ui/material_ui.dart';

/// A month's facts by subject, and its questions.
class MonthPage extends StatelessWidget {
  const MonthPage({required this.month, super.key});

  final String month;

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
