/// Quizzes: which questions belong together, and how a sheet is marked.
library;

import '../core/bn.dart';
import '../core/strings.dart';
import '../data/models.dart';

/// ক, খ, গ … as on the exam's answer sheet.
const optionLetters = ['ক', 'খ', 'গ', 'ঘ', 'ঙ', 'চ'];

/// A question left blank, as candidates do when unsure: no mark, no penalty.
const blank = -1;

enum QuizKind {
  /// The questions of one edition.
  daily,

  /// A Friday's revision.
  weekly,

  /// A month's daily questions together.
  monthly,
}

/// One quiz. [id] is its name in the database: `daily:2026-12-22`,
/// `weekly:2026-12-18`, `monthly:2026-12`.
class Quiz {
  const Quiz({required this.kind, required this.key, required this.title, required this.questions, this.origins = const {}});

  final QuizKind kind;

  /// The edition's key, or the month as yyyy-MM.
  final String key;
  final String title;
  final List<Mcq> questions;

  /// Which edition a question is from, by the question's id, where that isn't
  /// the quiz's own [key].
  final Map<String, String> origins;

  String get id => quizId(kind, key);

  /// The key of the edition [q] is from, if it is known.
  String? editionOf(Mcq q) => origins[q.id] ?? (kind == QuizKind.daily ? key : null);

  /// The same quiz with its questions as they stand in [now], by their ids. (A
  /// question with other words has another id.)
  Quiz withKeys(Map<String, Mcq> now) => Quiz(kind: kind, key: key, title: title, questions: [for (final q in questions) now[q.id] ?? q], origins: origins);

  static Quiz? daily(Edition e) =>
      e.mcqs.isEmpty ? null : Quiz(kind: QuizKind.daily, key: e.key, title: e.extra ? S.quizOfExtra(bnDayMonthOf(e.date)) : S.quizOfDate(bnDayMonthOf(e.date)), questions: e.mcqs);

  static Quiz? weekly(Edition e) => e.weekly == null || e.weekly!.mcqs.isEmpty ? null : Quiz(kind: QuizKind.weekly, key: e.key, title: S.weeklyQuiz, questions: e.weekly!.mcqs);
}

String quizId(QuizKind kind, String key) => '${kind.name}:$key';

/// What [id] names, or null when it is no quiz's name.
(QuizKind, String)? quizName(String id) {
  final at = id.indexOf(':');
  final kind = at < 0 ? null : QuizKind.values.asNameMap()[id.substring(0, at)], key = id.substring(at + 1);
  if (kind == null || !(kind == QuizKind.monthly ? parseDay('$key-01') != null : isEditionKey(key))) return null;
  return (kind, key);
}

/// The answers given so far, by question id: an option's index or [blank].
typedef Answers = Map<String, int>;

/// A marked sheet.
class Score {
  const Score({required this.right, required this.wrong, required this.left, required this.total});

  final int right;
  final int wrong;

  /// Left blank.
  final int left;
  final int total;

  int get answered => right + wrong + left;
  bool get finished => answered == total;

  /// The preliminary test's marking: 1 for a right answer, half a mark off
  /// for a wrong one.
  double get mark => right - wrong * 0.5;

  factory Score.of(List<Mcq> questions, Answers answers) {
    var right = 0, wrong = 0, left = 0;
    for (final q in questions) {
      switch (answers[q.id]) {
        case null:
          break;
        case blank:
          left++;
        case final a when a == q.answer:
          right++;
        default:
          wrong++;
      }
    }
    return Score(right: right, wrong: wrong, left: left, total: questions.length);
  }

  @override
  bool operator ==(Object other) => other is Score && other.right == right && other.wrong == wrong && other.left == left && other.total == total;

  @override
  int get hashCode => Object.hash(right, wrong, left, total);

  @override
  String toString() => 'Score($right right, $wrong wrong, $left blank of $total)';
}
