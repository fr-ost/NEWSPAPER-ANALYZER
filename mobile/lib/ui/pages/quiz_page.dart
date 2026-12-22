import 'package:material_ui/material_ui.dart';

/// One quiz, its result, and the look back at the answers.
class QuizPage extends StatelessWidget {
  const QuizPage({required this.quiz, this.question, super.key});

  final String quiz;
  final String? question;

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
