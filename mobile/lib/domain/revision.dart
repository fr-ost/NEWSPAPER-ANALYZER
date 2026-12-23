/// A month's revision, put together on the phone from the month's editions.
library;

import '../core/bn.dart';
import '../core/search_text.dart';
import '../core/strings.dart';
import '../data/models.dart';
import 'quiz.dart';

/// A story's facts to remember, under its headline: a fact alone doesn't say
/// what it is about.
class RevisionStory {
  const RevisionStory({required this.edition, required this.date, required this.id, required this.headline, required this.facts});

  /// The key of the edition it is from, and the story in it.
  final String edition;
  final DateTime date;
  final String id;
  final String headline;
  final List<String> facts;
}

class MonthRevision {
  const MonthRevision({required this.month, required this.editions, required this.stories, required this.questions, required this.origins});

  /// yyyy-MM
  final String month;
  final int editions;

  /// The month's stories with prelims facts by subject, the subjects in the
  /// syllabus's order and the newest story first.
  final Map<Subject, List<RevisionStory>> stories;

  /// The month's daily questions, newest first, and the edition of each by
  /// the question's id.
  final List<Mcq> questions;
  final Map<String, String> origins;

  Iterable<RevisionStory> get _all => stories.values.expand((s) => s);
  int get storyCount => _all.length;
  int get factCount => _all.fold(0, (n, s) => n + s.facts.length);

  /// The first day of the month.
  DateTime get date => monthDate(month);

  /// Whether the month is over on [today], so that its quiz stands still.
  bool overOn(DateTime today) => !today.isBefore(DateTime.utc(date.year, date.month + 1));

  /// All questions, or only those named in [only], in that order: the sheet
  /// as it was when the reader began.
  Quiz? quiz({List<String>? only}) {
    final byId = {for (final q in questions) q.id: q};
    final asked = only == null ? questions : [for (final id in only) ?byId[id]];
    return asked.isEmpty ? null : Quiz(kind: QuizKind.monthly, key: month, title: S.monthlyQuizOf(bnMonthYear(date)), questions: asked, origins: origins);
  }

  /// From the month's [editions], in any order. A question of general
  /// knowledge with an answer that was asked for before counts once, and a
  /// fact that a follow-up repeats in the same words is listed once.
  factory MonthRevision.of(String month, Iterable<Edition> editions) {
    final own = editions.where((e) => e.key.startsWith('$month-')).toList()..sort((a, b) => compareEditions(b.key, a.key));
    final bySubject = <Subject, List<RevisionStory>>{};
    final seenFacts = <String>{}, seenQuestions = <String>{}, seenAnswers = <String>{};
    final questions = <Mcq>[];
    final origins = <String, String>{};
    for (final e in own) {
      for (final s in e.stories) {
        final facts = [
          for (final f in s.prelimsFacts)
            if (seenFacts.add(f.text)) f.text,
        ];
        if (facts.isEmpty) continue;
        bySubject.putIfAbsent(s.subject, () => []).add(RevisionStory(edition: e.key, date: e.date, id: s.id, headline: s.headline, facts: facts));
      }
      for (final q in e.mcqs) {
        if (!seenQuestions.add(q.id)) continue;
        if (q.generalKnowledge && !seenAnswers.add(SearchText(q.options[q.answer]).text)) continue;
        questions.add(q);
        origins[q.id] = e.key;
      }
    }
    int order(Subject s) {
      final i = subjects.indexWhere((x) => x.id == s.id);
      return i < 0 ? subjects.length : i;
    }

    final keys = bySubject.keys.toList()..sort((a, b) => order(a).compareTo(order(b)));
    return MonthRevision(month: month, editions: own.length, stories: {for (final k in keys) k: bySubject[k]!}, questions: questions, origins: origins);
  }
}

/// The first day of a yyyy-MM month.
DateTime monthDate(String month) => DateTime.utc(int.parse(month.substring(0, 4)), int.parse(month.substring(5)));
