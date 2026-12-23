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
  Set<String> _retaken = {};
  List<SubjectScore> _scores = const [];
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
  /// A date's own edition is never out before eight: if it is here, the day
  /// has begun, and it is the phone's clock that is slow.
  DateTime get today => _latest?.key == isoDay(date) ? date : readingDay(now);

  /// The date in Bangladesh: before eight in the morning the day after
  /// [today].
  DateTime get date {
    final d = toDhaka(now);
    return DateTime.utc(d.year, d.month, d.day);
  }

  /// Reads everything the first screen needs.
  Future<void> load() async {
    final loaded = await (_store.reads(), _store.answers(), _store.results(), _store.retaken(), _store.saved(), _store.days(), _store.sheets(), _store.firstDay(today)).wait;
    _reads = loaded.$1;
    _answers = loaded.$2;
    _results = loaded.$3;
    _retaken = loaded.$4;
    _saved = loaded.$5;
    _days = loaded.$6;
    _sheets = loaded.$7;
    _firstDay = loaded.$8;
    await refresh();
  }

  /// Looks whether something was stored meanwhile, by the check in the
  /// background too, or whether another day has begun.
  Future<void> wake() async {
    if (await _store.changes() != _seen) return refresh();
    if (_asOf == (today, date)) return;
    _asOf = (today, date);
    notifyListeners();
  }

  /// What the pages were last told of: the store's number of it, and the day.
  String? _seen;
  (DateTime, DateTime)? _asOf;

  /// Reads the list of editions again. An edition whose file is the same stays
  /// the same: who reads in it isn't disturbed.
  Future<void> refresh() async {
    final turn = ++_turn;
    // First of all, so that what comes from now on is looked for again.
    final changes = await _store.changes();
    final editions = await _store.editions();
    final marks = {
      for (final e in editions)
        if (e.stored) e.key: e.hash!,
    };
    // A day's morning edition comes before its extra ones.
    final newest = editions.where((e) => e.stored).firstOrNull;
    final latest = newest == null
        ? null
        : newest.key == _latest?.key && newest.hash == _marks[newest.key]
        ? _latest
        : await _store.edition(newest.key);
    // Its text was damaged and is gone now: then the one before it.
    if (newest != null && latest == null && turn == _turn) return refresh();
    // What has been corrected is opened: questions of it may lie before the
    // reader, and are marked by the key they have now.
    final corrected = [
      for (final MapEntry(:key, value: mark) in marks.entries)
        if (key != latest?.key && _marks[key] != null && _marks[key] != mark) ?await _store.edition(key),
    ];
    final listedOn = await _store.meta('listedOn');
    final results = await _store.results(), scores = await _store.subjectScores(), saved = {for (final s in await _store.saved()) (s.kind, s.id): s};
    // A later call has read something newer.
    if (turn != _turn) return;
    _seen = changes;
    _asOf = (today, date);
    _listedOn = listedOn;
    _editions = editions;
    _latest = latest;
    _open.removeWhere((key, _) => marks[key] != _marks[key]);
    for (final e in [...corrected, ?latest]) {
      _open[e.key] = e;
    }
    if (!mapEquals(marks, _marks)) _revision++;
    _marks = marks;
    // A corrected edition may have changed what was noted of it. What the
    // reader has done meanwhile isn't undone.
    _scores = scores;
    _results.updateAll((quiz, was) => results[quiz] ?? was);
    _saved = [for (final s in _saved) saved[(s.kind, s.id)] ?? s];
    notifyListeners();
    if (latest == null) return;
    await _settle(Quiz.daily(latest));
    await _settle(Quiz.weekly(latest));
  }

  int _turn = 0, _revision = 0;

  /// The mark of each edition's file on the phone.
  Map<String, String> _marks = const {};

  /// Another number once an edition has come, changed or gone: what is read
  /// from the phone has to be read again then.
  int get revision => _revision;

  /// Another word once the edition [key] itself has; null while it isn't here.
  String? versionOf(String key) => _marks[key];

  // ---- Editions

  /// Newest first; a day's extra editions follow its morning one.
  List<EditionInfo> get editions => _editions;

  /// The newest edition on the phone: a day's morning one or, as long as there
  /// is none, its first extra one.
  Edition? get latest => _latest;

  /// The day's extra editions that are on the phone, without [of] itself.
  List<EditionInfo> extras(Edition of) => [
    for (final e in _editions)
      if (e.extra && e.stored && e.date == of.date && e.key != of.key) e,
  ];

  EditionInfo? info(String key) => _editions.where((e) => e.key == key).firstOrNull;

  /// The edition from the phone, or null when it isn't here.
  Future<Edition?> edition(String key) async {
    final open = _open.remove(key);
    if (open != null) return _open[key] = open;
    // Those who ask while it is being read wait for the same one.
    return _opening[key] ??= _read(key).whenComplete(() {
      _opening.remove(key);
    });
  }

  final _opening = <String, Future<Edition?>>{};

  Future<Edition?> _read(String key) async {
    final mark = _marks[key], edition = await _store.edition(key);
    // It has changed in the meantime.
    if (_marks[key] != mark) return _read(key);
    if (edition == null) return null;
    _open[key] = edition;
    while (_open.length > _openLimit) {
      _open.remove(_open.keys.first);
    }
    return edition;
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
    final day = edition.mcqs.isEmpty ? _count(today) : null;
    notifyListeners();
    await _store.putRead(edition.key, story.id, now, day: day);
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

  /// The sheet is of a later try than the result, which is the first one's.
  bool isRetaken(Quiz quiz) => _retaken.contains(quiz.id);

  /// [quiz] with its questions as they are now: the answer key may have been
  /// corrected while it was open.
  Quiz corrected(Quiz quiz) => quiz.withKeys({
    for (final e in [..._open.values, ?_latest])
      for (final q in e.questions) q.id: q,
  });

  /// Fills in one answer. The one that completes the sheet makes the result,
  /// if this quiz has none yet, and counts the day. Throws when it couldn't be
  /// written down: until the app is ended it stands all the same.
  Future<void> answer(Quiz quiz, Mcq question, int choice) async {
    final sheet = _answers[quiz.id] ??= {}, done = _results[quiz.id];
    if (sheet.containsKey(question.id)) return;
    var at = now;
    // Another try is told from the first by its time (Store._later), and the
    // clock may have been ahead at the first.
    if (done != null && isRetaken(quiz)) {
      final after = done.at.add(const Duration(seconds: 2));
      if (at.isBefore(after)) at = after;
    }
    sheet[question.id] = choice;
    final marked = corrected(quiz), score = Score.of(marked.questions, sheet);
    QuizResult? first;
    String? day;
    if (score.finished) {
      if (!isDone(quiz)) _results[quiz.id] = first = QuizResult(quiz: quiz.id, right: score.right, wrong: score.wrong, left: score.left, at: at);
      day = _count(today);
    }
    List<String>? asked;
    if (quiz.kind == QuizKind.monthly && !_sheets.containsKey(quiz.id) && _isWhole(quiz)) _sheets[quiz.id] = asked = [for (final q in quiz.questions) q.id];
    notifyListeners();
    if (asked != null) await _store.putSheet(quiz.id, asked);
    final right = marked.questions.firstWhere((q) => q.id == question.id, orElse: () => question).answer;
    await _store.putAnswer(quiz.id, question, choice, mark: choice == blank ? -1 : (choice == right ? 1 : 0), at: at, result: first, day: day);
    _scores = await _store.subjectScores();
    notifyListeners();
  }

  /// A sheet can become full without another answer: when a correction takes
  /// the question out that was still open. The day of the last answer counts
  /// then.
  Future<void> _settle(Quiz? quiz) async {
    if (quiz == null || isDone(quiz) || answers(quiz.id).isEmpty) return;
    final score = Score.of(quiz.questions, answers(quiz.id));
    if (!score.finished) return;
    final at = await _store.lastAnswer(quiz.id) ?? now;
    if (isDone(quiz)) return;
    final result = _results[quiz.id] = QuizResult(quiz: quiz.id, right: score.right, wrong: score.wrong, left: score.left, at: at);
    final day = _count(readingDay(at));
    notifyListeners();
    try {
      await _store.putResult(result, day: day);
    } on Exception {
      // It is found again when the app starts the next time.
    }
  }

  /// A clean sheet for another try; the first result stays.
  Future<void> retake(Quiz quiz) async {
    _answers.remove(quiz.id);
    if (isDone(quiz)) _retaken.add(quiz.id);
    notifyListeners();
    await _store.clearAnswers(quiz.id);
  }

  Map<String, QuizResult> get results => _results;

  /// How the first answers went, by subject.
  List<SubjectScore> get scores => _scores;

  Future<MonthRevision> month(String month) async => MonthRevision.of(month, await _store.month(month));

  /// The quiz named [id] (see quizId); null when its edition isn't on the
  /// phone or asks nothing, and for a month that isn't over.
  Future<Quiz?> quiz(String id) async {
    final (kind, key) = quizName(id) ?? (null, '');
    final e = kind == QuizKind.daily || kind == QuizKind.weekly ? await edition(key) : null;
    final quiz = switch (kind) {
      QuizKind.monthly => monthQuiz(await month(key)),
      QuizKind.daily when e != null => Quiz.daily(e),
      QuizKind.weekly when e != null => Quiz.weekly(e),
      _ => null,
    };
    await _settle(quiz);
    return quiz;
  }

  /// The quiz of a month that is over, or null before that. Once begun it
  /// keeps its questions, as the month's last editions may still be
  /// rewritten; but while some of them aren't on the phone it grows with
  /// those that come.
  Quiz? monthQuiz(MonthRevision m) => m.overOn(today) ? m.quiz(only: _sheets[quizId(QuizKind.monthly, m.month)]) : null;

  /// A month's [quiz] asks what all of the month's editions do: none of them
  /// is missing, and the feed's list goes on beyond the month.
  bool _isWhole(Quiz quiz) {
    final from = quiz.origins.values.toSet();
    return _editions.any((e) => e.key.compareTo('${quiz.key}-99') > 0) && _editions.every((e) => !e.key.startsWith('${quiz.key}-') || e.stored && (e.mcqs == 0 || from.contains(e.key)));
  }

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

  /// The first day the reader could have done.
  DateTime get firstDay => firstDayOf(_days, firstUse: _firstDay ?? today, today: today, oldest: _editions.lastOrNull?.date);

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

  /// [day] counts now: its name if it didn't yet, to be written down.
  String? _count(DateTime day) => _days.add(isoDay(day)) ? isoDay(day) : null;

  // ---- Saved

  List<Saved> get saved => _saved;

  bool isSaved(String kind, String id) => _saved.any((s) => s.kind == kind && s.id == id);

  /// Keeps it, or lets it go. True when it is kept now. One that is taken
  /// back brings along when it was kept first, [at], and returns to its place.
  /// When it can't be written down, nothing has changed and it throws.
  Future<bool> toggleSaved({required String kind, required String id, required String edition, required Json body, DateTime? at}) async {
    final keep = !isSaved(kind, id), before = _saved;
    try {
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
    } on Exception {
      _saved = before;
      notifyListeners();
      rethrow;
    }
    return keep;
  }

  Future<List<Hit>> search(List<String> words, {String? subject, int limit = 60, int offset = 0}) => _store.search(words, subject: subject, limit: limit, offset: offset);

  Future<int> size() => _store.size();
}
