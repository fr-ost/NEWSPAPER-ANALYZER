/// How a quiz stands, in words, wherever one is offered.
library;

import 'dart:math' as math;

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../domain/quiz.dart';

/// Its name. The quiz of the date it is has one of its own.
String quizTitle(Library library, Quiz quiz) => quiz.id == quizId(QuizKind.daily, isoDay(library.date)) ? S.quizToday : quiz.title;

/// The quiz [id] of so many [questions]: still to do, begun and how far, or
/// done and how well.
String quizState(Library library, String id, int questions) {
  if (library.result(id) case final r?) return S.pracDone(r.right, r.total);
  // An answer to a question that was replaced since doesn't finish the quiz.
  final i = math.min(library.answers(id).length, questions - 1);
  return i > 0 ? S.pracPartial(i, questions) : S.pracNew;
}

/// What the button to a quiz says: [start] until it is begun.
String quizButton(Library library, Quiz quiz, {required String start}) {
  final result = library.result(quiz.id), answers = library.answers(quiz.id);
  if (quiz.questions.every((q) => answers.containsKey(q.id))) return S.resReview;
  if (result == null) return answers.isEmpty ? start : S.quizResume;
  // Another try that was left half-way opens where it stopped.
  return answers.length < result.total ? S.quizResume : S.resReview;
}
