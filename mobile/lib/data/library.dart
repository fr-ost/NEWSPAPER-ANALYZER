import 'package:flutter/foundation.dart';

import '../core/bn.dart';
import '../domain/quiz.dart';
import '../domain/revision.dart';
import '../domain/streak.dart';
import 'models.dart';
import 'store.dart';

/// What the screens show: the editions on the phone and what the reader has
/// done with them. Small things are kept in memory, so that a screen can be
/// drawn at once; editions are read when they are opened.
class Library extends ChangeNotifier {
  Library(this._store, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final Store _store;
  final DateTime Function() _clock;

  List<EditionInfo> _editions = const [];
  Map<String, Set<String>> _reads = {};
  Map<String, Answers> _answers = {};
  Map<String, QuizResult> _results = {};
  List<Saved> _saved = const [];
  Set<String> _days = {};
  Map<String, List<String>> _sheets = {};
  DateTime? _firstDay;
  String? _listedOn;
  Edition? _latest;

  /// The editions last opened, newest use last.
  final Map<String, Edition> _open = {};
  static const _openLimit = 24;

  DateTime get now => _clock();

  /// The reader's day, which runs from one edition to the next (readingDay).
  DateTime get today => readingDay(now);

  /// The date in Bangladesh: before eight in the morning the day after
  /// [today].
  DateTime get date {
    final d = toDhaka(now);
    return DateTime.utc(d.year, d.month, d.day);
  }

  /// Reads everything the first screen needs.
  Future<void> load() async {
    final loaded = await (_store.reads(), _store.answers(), _store.results(), _store.saved(), _store.days(), _store.sheets()).wait;
    _reads = loaded.$1;
    _answers = loaded.$2;
    _results = loaded.$3;
    _saved = loaded.$4;
    _days = loaded.$5;
    _sheets = loaded.$6;
    _firstDay = await _store.firstDay(today);
    await refresh();
  }

  /// Reads the list of editions again, after the feed or the background
  /// check has stored something.
  Future<void> refresh() async {
    final turn = ++_turn;
    final editions = await _store.editions();
    final newest = editions.where((e) => e.stored && !e.extra).firstOrNull;
    final latest = newest == null ? null : await _store.edition(newest.key);
    final listedOn = await _store.meta('listedOn');
    // A later call has read something newer.
    if (turn != _turn) return;
    _listedOn = listedOn;
    _editions = editions;
    _latest = latest;
    _open.clear();
    if (latest != null) _open[latest.key] = latest;
    _revision++;
    notifyListeners();
  }

  int _turn = 0, _revision = 0;

  /// Another number once an edition may have come or changed: what is read
  /// from the phone has to be read again then.
  int get revision => _revision;

  // ---- Editions

  /// Newest first; a day's extra editions follow its morning one.
  List<EditionInfo> get editions => _editions;

  /// The newest morning edition on the phone.
  Edition? get latest => _latest;

  /// The day's extra editions that are on the phone.
  List<EditionInfo> extras(Edition of) => [
    for (final e in _editions)
      if (e.extra && e.stored && e.date == of.date) e,
  ];

  EditionInfo? info(String key) => _editions.where((e) => e.key == key).firstOrNull;

  /// The edition from the phone, or null when it isn't here.
  Future<Edition?> edition(String key) async {
    final open = _open.remove(key) ?? await _store.edition(key);
    if (open == null) return null;
    _open[key] = open;
    if (_open.length > _openLimit) _open.remove(_open.keys.first);
    return open;
  }

  /// The edition if it was opened lately, without waiting.
  Edition? peek(String key) => _open[key];

  // ---- Reading

  bool isRead(String edition, String story) => _reads[edition]?.contains(story) ?? false;

  int readCount(Edition e) => e.stories.where((s) => isRead(e.key, s.id)).length;

  /// Stories read of an edition that isn't open: it may count one that a
  /// later version of the edition no longer has.
  int readsOf(String key) => _reads[key]?.length ?? 0;

  /// Where to go on reading: the first story not read yet, or null.
  Story? nextUnread(Edition e) => e.stories.where((s) => !isRead(e.key, s.id)).firstOrNull;

  Future<void> markRead(Edition edition, Story story) async {
    if (isRead(edition.key, story.id)) return;
    (_reads[edition.key] ??= {}).add(story.id);
    final done = edition.mcqs.isEmpty && await _countDay();
    notifyListeners();
    await _store.putRead(edition.key, story.id, now);
    if (done) notifyListeners();
  }

  // ---- Quizzes

  /// The answers on the sheet as it lies now.
  Answers answers(String quiz) => _answers[quiz] ?? const {};

  QuizResult? result(String quiz) => _results[quiz];

  /// Finished once, whatever the edition says since: a question may have been
  /// corrected or replaced after the reader answered it.
  bool isDone(Quiz quiz) => _results.containsKey(quiz.id);

  /// Started for the first time and not finished.
  bool isOpen(Quiz quiz) => !isDone(quiz) && answers(quiz.id).isNotEmpty;

  /// Fills in one answer. The one that completes the sheet makes the result,
  /// if this quiz has none yet, and counts the day.
  Future<void> answer(Quiz quiz, Mcq question, int choice) async {
    final sheet = _answers[quiz.id] ??= {};
    if (sheet.containsKey(question.id)) return;
    if (quiz.kind == QuizKind.monthly && !_sheets.containsKey(quiz.id)) {
      await _store.putSheet(quiz.id, _sheets[quiz.id] = [for (final q in quiz.questions) q.id]);
    }
    sheet[question.id] = choice;
    final score = Score.of(quiz.questions, sheet);
    QuizResult? first;
    if (score.finished) {
      if (!_results.containsKey(quiz.id)) {
        first = QuizResult(quiz: quiz.id, right: score.right, wrong: score.wrong, left: score.left, at: now);
        _results[quiz.id] = first;
      }
      await _countDay();
    }
    notifyListeners();
    await _store.putAnswer(quiz.id, question, choice, mark: choice == blank ? -1 : (choice == question.answer ? 1 : 0), at: now);
    if (first != null) await _store.putResult(first);
  }

  /// A clean sheet for another try; the first result stays.
  Future<void> retake(Quiz quiz) async {
    _answers.remove(quiz.id);
    notifyListeners();
    await _store.clearAnswers(quiz.id);
  }

  Map<String, QuizResult> get results => _results;

  Future<List<SubjectScore>> subjectScores() => _store.subjectScores();

  Future<MonthRevision> month(String month) async => MonthRevision.of(month, await _store.month(month));

  /// The quiz named [id] (see quizId); null when its edition isn't on the
  /// phone or asks nothing, and for a month that isn't over.
  Future<Quiz?> quiz(String id) async {
    final (kind, key) = quizName(id) ?? (null, '');
    switch (kind) {
      case null:
        return null;
      case QuizKind.monthly:
        return monthQuiz(await month(key));
      case QuizKind.daily || QuizKind.weekly:
        final e = await edition(key);
        return e == null
            ? null
            : kind == QuizKind.daily
            ? Quiz.daily(e)
            : Quiz.weekly(e);
    }
  }

  /// The quiz of a month that is over, or null before that. Once begun it
  /// keeps its questions: the month's last editions may still be rewritten.
  Quiz? monthQuiz(MonthRevision m) => m.overOn(today) ? m.quiz(only: _sheets[quizId(QuizKind.monthly, m.month)]) : null;

  /// The story a question or a revision item is about: in [edition] if that
  /// is known and has it, else in the newest edition that does.
  Future<(Edition, Story)?> findStory(String id, {String? edition}) async {
    for (final key in {?edition, ?await _store.editionWith(id)}) {
      final e = await this.edition(key);
      final s = e?.story(id);
      if (e != null && s != null) return (e, s);
    }
    return null;
  }

  // ---- Days

  /// The days that count, as yyyy-MM-dd (see readingDay).
  Set<String> get days => _days;

  /// The day the app was first used.
  DateTime get firstDay => _firstDay ?? today;

  Streak get streak => Streak.of(_days, today, without: withoutEdition);

  /// Past days on which no edition came out. The feed's list must have been
  /// read on a later day to say so, and it says nothing of days before its
  /// first edition.
  Iterable<String> get withoutEdition sync* {
    final until = parseDay(_listedOn);
    if (until == null || _editions.isEmpty) return;
    final had = {
      for (final e in _editions)
        if (!e.extra) isoDay(e.date),
    };
    for (var d = _editions.last.date.add(const Duration(days: 1)); d.isBefore(until); d = d.add(const Duration(days: 1))) {
      if (!had.contains(isoDay(d))) yield isoDay(d);
    }
  }

  /// Today counts now. True if it didn't yet.
  Future<bool> _countDay() async {
    final day = isoDay(today);
    if (!_days.add(day)) return false;
    await _store.putDay(day);
    return true;
  }

  // ---- Saved

  List<Saved> get saved => _saved;

  bool isSaved(String kind, String id) => _saved.any((s) => s.kind == kind && s.id == id);

  /// Keeps it, or lets it go. True when it is kept now. One that is taken
  /// back brings along when it was kept first, [at], and returns to its place.
  Future<bool> toggleSaved({required String kind, required String id, required String edition, required Json body, DateTime? at}) async {
    final keep = !isSaved(kind, id);
    if (keep) {
      final s = Saved(kind: kind, id: id, edition: edition, body: body, at: at ?? now);
      final place = at == null ? 0 : _saved.indexWhere((o) => !o.at.isAfter(at));
      _saved = [..._saved]..insert(place < 0 ? _saved.length : place, s);
      notifyListeners();
      await _store.putSaved(s);
    } else {
      _saved = [
        for (final s in _saved)
          if (s.kind != kind || s.id != id) s,
      ];
      notifyListeners();
      await _store.removeSaved(kind, id);
    }
    return keep;
  }

  Future<List<Hit>> search(List<String> words, {String? subject, int limit = 60, int offset = 0}) => _store.search(words, subject: subject, limit: limit, offset: offset);

  Future<int> size() => _store.size();
}
