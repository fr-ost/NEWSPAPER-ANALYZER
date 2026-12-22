import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/bn.dart';
import '../core/search_text.dart';
import 'models.dart';

/// An edition as the archive lists it: known from the index, and perhaps
/// also on the phone.
class EditionInfo {
  const EditionInfo({required this.key, required this.date, required this.stories, required this.mcqs, required this.weekly, required this.weeklyMcqs, required this.headlines, required this.hash});

  final String key;
  final DateTime date;
  final int stories;
  final int mcqs;
  final bool weekly;

  /// Questions of the weekly revision, once the edition is on the phone.
  final int weeklyMcqs;
  final List<String> headlines;

  /// The mark of the file that is on the phone; null when none is.
  final String? hash;

  /// The whole edition is on the phone.
  bool get stored => hash != null;

  bool get extra => editionSeq(key) > 0;
}

/// An edition as it goes to the phone: its text packed, and what the search
/// looks through. To make one takes a cheap phone longer than there is between
/// two frames.
class PackedEdition {
  /// [hash] is that of the file as it came, if [text] was one.
  PackedEdition(this.edition, String text, {String? hash})
    : hash = hash ?? fileHash(utf8.encode(text)),
      body = Uint8List.fromList(gzip.encode(utf8.encode(text))),
      search = [for (final s in edition.stories.take(100)) SearchText(s.texts.join('\n')).text];

  final Edition edition;
  final String hash;
  final Uint8List body;

  /// One text for each story.
  final List<String> search;

  /// A [file] of the feed, read and packed beside the app's own work. It must
  /// hold the edition [key].
  static Future<PackedEdition> of(Uint8List file, String key) => Isolate.run(() {
    final text = utf8.decode(file);
    return PackedEdition(Edition.fromJson(jsonDecode(text), expectedKey: key), text, hash: fileHash(file));
  });
}

/// A story the search found.
class Hit {
  const Hit({required this.edition, required this.story, required this.headline, required this.subject});

  final String edition;
  final String story;
  final String headline;

  /// The subject's id.
  final String subject;
}

/// A finished quiz: its first result, the one that counts.
class QuizResult {
  const QuizResult({required this.quiz, required this.right, required this.wrong, required this.left, required this.at});

  final String quiz;
  final int right;
  final int wrong;
  final int left;
  final DateTime at;

  int get total => right + wrong + left;
  double get mark => right - wrong * 0.5;
}

/// Something the reader kept: a copy, so it outlasts a rewritten edition.
class Saved {
  const Saved({required this.kind, required this.id, required this.edition, required this.body, required this.at});

  /// [story] or [question].
  final String kind;
  final String id;
  final String edition;
  final Json body;
  final DateTime at;

  static const story = 'story', question = 'mcq';
}

typedef SubjectScore = ({String subject, int right, int wrong});

/// The app's two databases. All SQL is here.
///
/// The editions can be fetched again at any time and grow for years; what the
/// reader did with them can't, and stays small. The phone's backup takes the
/// second file only (res/xml/backup_rules.xml): above 25 MB it would take
/// nothing at all, without a word.
class Store {
  Store._(this._content, this._user);

  final Database _content;
  final Database _user;

  static const contentFile = 'content.db';
  static const userFile = 'user.db';
  static const _version = 1;

  /// Opens the databases in [folder], or new ones in memory without it.
  ///
  /// [shared] is for the app itself. The background check runs in an engine
  /// of its own and must have its own connection: the plugin would otherwise
  /// hand it the app's, and closing one would close both.
  ///
  /// [afresh] begins with an empty content database, whatever the old one
  /// held. The reader's own is never thrown away.
  static Future<Store> open({required DatabaseFactory factory, String? folder, bool shared = true, bool afresh = false}) async {
    if (afresh && folder != null) await factory.deleteDatabase(p.join(folder, contentFile));
    Future<Database> file(String name, List<String> schema) async {
      final path = folder == null ? inMemoryDatabasePath : p.join(folder, name);
      Future<Database> open() => factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: _version,
          singleInstance: shared && folder != null,
          // Android may end the app in the middle of a write and keep its
          // process. The database would stay in that transaction there, and
          // the next start wait for it without an end.
          rollbackActiveTransactionOnOpen: true,
          onCreate: (db, _) async {
            final batch = db.batch();
            schema.forEach(batch.execute);
            await batch.commit(noResult: true);
          },
        ),
      );
      try {
        return await open();
      } on DatabaseException catch (e) {
        // A file that is no database any more helps nobody. Any other
        // trouble, such as a full disk, passes, so the file stays.
        if (!const {11, 26}.contains((e.getResultCode() ?? 0) & 0xFF)) rethrow;
        await factory.deleteDatabase(path);
        return open();
      }
    }

    return Store._(await file(contentFile, _contentSchema), await file(userFile, _userSchema));
  }

  static const _contentSchema = [
    // One row for every edition the feed lists. body is the edition's JSON as
    // it came, gzipped (a fifth of the size), null until it has been fetched,
    // and hash the mark of that file (fileHash). feed_hash is the mark the
    // feed's list gives, if it gives one: the two differ once the feed has
    // another version. tried is when that version was last asked for, in vain
    // or, without a mark, at all.
    '''CREATE TABLE editions(
      key TEXT PRIMARY KEY NOT NULL, day TEXT NOT NULL, seq INTEGER NOT NULL,
      stories INTEGER NOT NULL, mcqs INTEGER NOT NULL, weekly INTEGER NOT NULL, weekly_mcqs INTEGER NOT NULL DEFAULT 0,
      headlines TEXT NOT NULL, listed INTEGER NOT NULL DEFAULT 0, feed_hash TEXT, hash TEXT, tried INTEGER NOT NULL DEFAULT 0, body BLOB)''',
    'CREATE INDEX editions_by_day ON editions(day DESC, seq)',
    // The search: each story's text as SearchText makes it. The highest
    // number is the first to show (_ord): a search reads from there and stops
    // when its page is full.
    '''CREATE TABLE stories(
      ord INTEGER PRIMARY KEY, edition TEXT NOT NULL, id TEXT NOT NULL,
      headline TEXT NOT NULL, subjects TEXT NOT NULL, search TEXT NOT NULL,
      UNIQUE(edition, id))''',
    'CREATE INDEX stories_by_id ON stories(id)',
    'CREATE TABLE meta(k TEXT PRIMARY KEY NOT NULL, v TEXT NOT NULL) WITHOUT ROWID',
  ];

  static const _userSchema = [
    'CREATE TABLE reads(edition TEXT NOT NULL, story TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY(edition, story)) WITHOUT ROWID',
    'CREATE TABLE answers(quiz TEXT NOT NULL, question TEXT NOT NULL, choice INTEGER NOT NULL, at INTEGER NOT NULL, PRIMARY KEY(quiz, question)) WITHOUT ROWID',
    'CREATE TABLE results(quiz TEXT PRIMARY KEY NOT NULL, right INTEGER NOT NULL, wrong INTEGER NOT NULL, blank INTEGER NOT NULL, at INTEGER NOT NULL) WITHOUT ROWID',
    // The first answer ever given to a question, whichever quiz asked it.
    // With the choice, so that a corrected answer key corrects the mark.
    'CREATE TABLE firsts(question TEXT PRIMARY KEY NOT NULL, subject TEXT NOT NULL, choice INTEGER NOT NULL, mark INTEGER NOT NULL, at INTEGER NOT NULL) WITHOUT ROWID',
    '''CREATE TABLE saved(kind TEXT NOT NULL, id TEXT NOT NULL, edition TEXT NOT NULL, body TEXT NOT NULL, at INTEGER NOT NULL,
      PRIMARY KEY(kind, id)) WITHOUT ROWID''',
    // A monthly quiz's questions, as they were when the reader began.
    'CREATE TABLE sheets(quiz TEXT PRIMARY KEY NOT NULL, questions TEXT NOT NULL) WITHOUT ROWID',
    // The days that count for the streak, and the day the app was first used.
    'CREATE TABLE days(day TEXT PRIMARY KEY NOT NULL) WITHOUT ROWID',
    'CREATE TABLE start(day TEXT NOT NULL)',
  ];

  Future<void> close() async {
    await _content.close();
    await _user.close();
  }

  // ---- Editions

  Future<List<EditionInfo>> editions() async {
    final rows = await _content.rawQuery(
      "SELECT key, day, stories, mcqs, weekly, weekly_mcqs, headlines, CASE WHEN body IS NOT NULL THEN ifnull(hash, '') END AS mark FROM editions ORDER BY day DESC, seq ASC",
    );
    return [
      for (final r in rows)
        EditionInfo(
          key: r['key']! as String,
          date: DateTime.parse('${r['day']}T00:00:00Z'),
          stories: r['stories']! as int,
          mcqs: r['mcqs']! as int,
          weekly: r['weekly'] == 1,
          weeklyMcqs: r['weekly_mcqs']! as int,
          headlines: (jsonDecode(r['headlines']! as String) as List).cast<String>(),
          hash: r['mark'] as String?,
        ),
    ];
  }

  /// Another number once an edition has come, changed or gone, or the list
  /// names others: also by the check in the background, which writes over a
  /// connection of its own.
  Future<String?> changes() => meta('changes');
  static const _changed = "INSERT OR REPLACE INTO meta(k, v) VALUES('changes', ifnull((SELECT v FROM meta WHERE k = 'changes'), 0) + 1)";

  static Edition _unpack(Object? body) => Edition.fromJson(jsonDecode(utf8.decode(gzip.decode(body! as Uint8List))));

  static Edition? _whole(Object? body) {
    try {
      return _unpack(body);
    } on FormatException {
      return null;
    }
  }

  /// The edition [key], or null when it isn't on the phone. One whose text was
  /// damaged there isn't any more, so that it is fetched again.
  Future<Edition?> edition(String key) async {
    final rows = await _content.query('editions', columns: ['body'], where: 'key = ? AND body IS NOT NULL', whereArgs: [key]);
    if (rows.isEmpty) return null;
    final edition = _whole(rows.first['body']);
    if (edition == null) await _drop([key]);
    return edition;
  }

  Future<void> _drop(List<String> keys) async {
    if (keys.isEmpty) return;
    final batch = _content.batch()..rawInsert(_changed);
    for (final key in keys) {
      batch
        ..delete('stories', where: 'edition = ?', whereArgs: [key])
        ..update('editions', {'body': null, 'hash': null, 'tried': 0}, where: 'key = ?', whereArgs: [key]);
    }
    await batch.commit(noResult: true);
  }

  /// The newest edition on the phone that has the story [id].
  Future<String?> editionWith(String id) async {
    final rows = await _content.query('stories', columns: ['edition'], where: 'id = ?', whereArgs: [id], orderBy: 'ord DESC', limit: 1);
    return rows.firstOrNull?['edition'] as String?;
  }

  /// All editions on the phone of [month] (yyyy-MM), newest first.
  Future<List<Edition>> month(String month) async {
    final rows = await _content.query('editions', columns: ['key', 'body'], where: 'day LIKE ? AND body IS NOT NULL', whereArgs: ['$month-%'], orderBy: 'day DESC, seq ASC');
    // Up to 31 editions: too much to unpack between two frames.
    final editions = await _unpackAll([for (final r in rows) r['body']]);
    await _drop([
      for (final (i, e) in editions.indexed)
        if (e == null) rows[i]['key']! as String,
    ]);
    return editions.nonNulls.toList();
  }

  static Future<List<Edition?>> _unpackAll(List<Object?> bodies) => Isolate.run(() => [for (final b in bodies) _whole(b)]);

  /// The editions whose text is on the phone.
  Future<Set<String>> stored() async => {
    for (final r in await _content.query('editions', columns: ['key'], where: 'body IS NOT NULL')) r['key']! as String,
  };

  /// The mark of the version on the phone, or null when there is none.
  Future<String?> hashOf(String key) async => (await _content.query('editions', columns: ['hash'], where: 'key = ? AND body IS NOT NULL', whereArgs: [key])).firstOrNull?['hash'] as String?;

  /// The feed's list names the edition [key].
  Future<bool> listed(String key) async => (await _content.query('editions', columns: ['key'], where: 'key = ? AND listed = 1', whereArgs: [key])).isNotEmpty;

  /// What to fetch, newest first and at most [limit]: the editions whose text
  /// isn't here or isn't the feed's any more, but nothing that was asked for
  /// in vain after [before]. (After [now] can only have been a clock that ran
  /// ahead.) What was never asked for goes before what was. A list without
  /// marks doesn't say what has changed: then the days from [rewritten] on
  /// are asked for again.
  Future<List<({String key, String? hash})>> wanted(int limit, {required DateTime now, required DateTime before, required DateTime rewritten}) async {
    final rows = await _content.rawQuery(
      '''
      SELECT key, feed_hash FROM editions
      WHERE listed = 1 AND (tried <= ? OR tried > ?) AND (body IS NULL OR CASE WHEN feed_hash IS NULL THEN day >= ? ELSE feed_hash IS NOT hash END)
      ORDER BY tried > 0, day DESC, seq ASC LIMIT ?''',
      [before.millisecondsSinceEpoch, now.millisecondsSinceEpoch, _day(rewritten), limit],
    );
    return [for (final r in rows) (key: r['key']! as String, hash: r['feed_hash'] as String?)];
  }

  Future<void> setTried(String key, DateTime at) => _content.update('editions', {'tried': at.millisecondsSinceEpoch}, where: 'key = ?', whereArgs: [key]);

  /// Takes over the feed's list, written at [writtenAt] if that is known, with
  /// the notes in [meta] that belong to it. An edition that is already on the
  /// phone keeps what its own text says, and stays also when the list no
  /// longer names it. Two kinds go: what earlier lists named and this one
  /// doesn't, if its text isn't here, and an edition of a day after the list
  /// was written, which can only have come from a false one.
  Future<void> putIndex(FeedIndex index, {String writtenAt = '', Map<String, String?> meta = const {}}) => _content.transaction((txn) async {
    final batch = txn.batch()
      ..rawInsert(_changed)
      ..rawUpdate('UPDATE editions SET listed = 2 WHERE listed = 1');
    for (final e in index.entries) {
      batch.rawInsert('INSERT OR IGNORE INTO editions(key, day, seq, stories, mcqs, weekly, headlines) VALUES(?,?,?,?,?,?,?)', _row(e));
      batch.rawUpdate('UPDATE editions SET stories = ?, mcqs = ?, weekly = ?, headlines = ? WHERE key = ? AND body IS NULL', [e.stories, e.mcqs, e.weekly ? 1 : 0, jsonEncode(e.headlines), e.key]);
      batch.rawUpdate('UPDATE editions SET tried = CASE WHEN listed = 0 OR feed_hash IS NOT ? THEN 0 ELSE tried END, listed = 1, feed_hash = ? WHERE key = ?', [e.hash, e.hash, e.key]);
    }
    final written = DateTime.tryParse(writtenAt);
    final gone = 'listed = 2 AND (body IS NULL${written == null ? '' : " OR day > '${_day(toDhaka(written))}'"})';
    batch
      ..rawDelete('DELETE FROM stories WHERE edition IN (SELECT key FROM editions WHERE $gone)')
      ..rawDelete('DELETE FROM editions WHERE $gone')
      ..rawUpdate('UPDATE editions SET listed = 0 WHERE listed = 2');
    for (final MapEntry(:key, :value) in meta.entries) {
      _putMeta(batch, key, value);
    }
    await batch.commit(noResult: true);
  });

  static List<Object?> _row(IndexEntry e) => [e.key, _day(e.date), editionSeq(e.key), e.stories, e.mcqs, e.weekly ? 1 : 0, jsonEncode(e.headlines)];

  /// Stores [edition], whose text is [body], in place of an older version.
  Future<void> putEdition(Edition edition, String body) => put([PackedEdition(edition, body)]);

  /// Several at once, or none if one fails.
  Future<void> putEditions(List<(Edition, String)> editions) => put([for (final (e, body) in editions) PackedEdition(e, body)]);

  Future<void> put(List<PackedEdition> editions) async {
    if (editions.isEmpty) return;
    // The answer keys as they were.
    final here = await stored(), were = <String, int>{};
    for (final PackedEdition(edition: e) in editions) {
      if (!here.contains(e.key)) continue;
      for (final q in (await edition(e.key))?.questions ?? const <Mcq>[]) {
        were[q.id] = q.answer;
      }
    }
    await _content.transaction((txn) async {
      final batch = txn.batch()..rawInsert(_changed);
      for (final PackedEdition(edition: e, :hash, :body, :search) in editions) {
        batch.rawInsert('INSERT OR IGNORE INTO editions(key, day, seq, stories, mcqs, weekly, headlines) VALUES(?,?,?,0,0,0,?)', [e.key, _day(e.date), e.seq, '[]']);
        batch.update(
          'editions',
          {
            'stories': e.stories.length,
            'mcqs': e.mcqs.length,
            'weekly': e.weekly == null ? 0 : 1,
            'weekly_mcqs': e.weekly?.mcqs.length ?? 0,
            'headlines': jsonEncode([for (final s in e.stories.take(3)) s.headline]),
            'body': body,
            'hash': hash,
          },
          where: 'key = ?',
          whereArgs: [e.key],
        );
        batch.delete('stories', where: 'edition = ?', whereArgs: [e.key]);
        for (final (i, s) in e.stories.take(search.length).indexed) {
          batch.insert('stories', {
            'ord': _ord(e, i),
            'edition': e.key,
            'id': s.id,
            'headline': s.headline,
            // With separators at both ends, so ",id," finds a whole id.
            'subjects': ',${s.subjects.map((x) => x.id).join(',')},',
            'search': search[i],
          });
        }
      }
      await batch.commit(noResult: true);
    });
    // A correction also reaches what the reader noted of the edition: the
    // copies they keep and, where the answer key was wrong, the marks.
    final kept = {
      for (final r in await _user.query('saved', columns: ['kind', 'id'])) (r['kind'], r['id']),
    };
    final batch = _user.batch();
    for (final PackedEdition(edition: e) in editions) {
      for (final s in e.stories.where((s) => kept.contains((Saved.story, s.id)))) {
        batch.update('saved', {'body': jsonEncode(s.raw)}, where: 'kind = ? AND id = ? AND edition = ?', whereArgs: [Saved.story, s.id, e.key]);
      }
      for (final q in e.questions) {
        if (kept.contains((Saved.question, q.id))) batch.update('saved', {'body': jsonEncode(q.raw)}, where: 'kind = ? AND id = ?', whereArgs: [Saved.question, q.id]);
        batch.rawUpdate('UPDATE firsts SET mark = (choice = ?) WHERE question = ? AND choice >= 0', [q.answer, q.id]);
        final was = were[q.id];
        if (was == null || was == q.answer) continue;
        batch
          ..rawUpdate(_remark, [-1, 1, q.id, was])
          ..rawUpdate(_remark, [1, -1, q.id, q.answer]);
      }
    }
    await batch.commit(noResult: true);
  }

  /// For the results of the sheets on which a question has the answer given
  /// last: so many more right and wrong. A result whose sheet has made room
  /// for another try stays as it is.
  static const _remark =
      'UPDATE results SET right = right + ?, wrong = wrong + ? '
      'WHERE quiz IN (SELECT quiz FROM answers WHERE question = ? AND choice = ?) AND NOT $_later';

  /// The sheet of a result is of a later try: it was begun after that. (The
  /// second is for the time the last answer took to be written.)
  static const _later = 'at + 1000 < (SELECT min(answers.at) FROM answers WHERE answers.quiz = results.quiz)';

  /// The number of the story at [place] in [e]: the later the day the higher,
  /// and within a day the morning edition and its first story highest.
  static int _ord(Edition e, int place) => (e.date.year * 10000 + e.date.month * 100 + e.date.day) * 100000 + (999 - e.seq) * 100 + 99 - place;

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  // ---- Search

  /// The stories that contain every one of [words] (see searchWords), in one
  /// of its spellings, and are about [subject], newest first.
  Future<List<Hit>> search(List<String> words, {String? subject, int limit = 60, int offset = 0}) async {
    final where = <String>[], args = <Object?>[];
    for (final w in words) {
      final ways = w.split('|');
      where.add('(${ways.map((_) => "instr(' ' || search || ' ', ?) > 0").join(' OR ')})');
      args.addAll(ways);
    }
    if (subject != null) {
      where.add('instr(subjects, ?) > 0');
      args.add(',$subject,');
    }
    final rows = await _content.query(
      'stories',
      columns: ['edition', 'id', 'headline', 'subjects'],
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: 'ord DESC',
      limit: limit,
      offset: offset,
    );
    return [for (final r in rows) Hit(edition: r['edition']! as String, story: r['id']! as String, headline: r['headline']! as String, subject: (r['subjects']! as String).split(',')[1])];
  }

  // ---- The reader

  Future<Map<String, Set<String>>> reads() async {
    final out = <String, Set<String>>{};
    for (final r in await _user.query('reads', columns: ['edition', 'story'])) {
      (out[r['edition']! as String] ??= {}).add(r['story']! as String);
    }
    return out;
  }

  /// Notes that a story was read and, if that makes it count, the [day].
  Future<void> putRead(String edition, String story, DateTime at, {String? day}) => _user.transaction((txn) async {
    await txn.insert('reads', {'edition': edition, 'story': story, 'at': at.millisecondsSinceEpoch}, conflictAlgorithm: ConflictAlgorithm.ignore);
    if (day != null) await _putDay(txn, day);
  });

  /// The answers given in every quiz: quiz id → question id → choice.
  Future<Map<String, Map<String, int>>> answers() async {
    final out = <String, Map<String, int>>{};
    for (final r in await _user.query('answers', columns: ['quiz', 'question', 'choice'])) {
      (out[r['quiz']! as String] ??= {})[r['question']! as String] = r['choice']! as int;
    }
    return out;
  }

  /// Notes the answer, and for the subject's score only the first one ever
  /// given to this question. [mark] is 1 right, 0 wrong, -1 left blank. With
  /// the one that completes the sheet come the [result] and the [day].
  Future<void> putAnswer(String quiz, Mcq question, int choice, {required int mark, required DateTime at, QuizResult? result, String? day}) => _user.transaction((txn) async {
    final ms = at.millisecondsSinceEpoch;
    await txn.insert('answers', {'quiz': quiz, 'question': question.id, 'choice': choice, 'at': ms}, conflictAlgorithm: ConflictAlgorithm.replace);
    await txn.insert('firsts', {'question': question.id, 'subject': question.subject.id, 'choice': choice, 'mark': mark, 'at': ms}, conflictAlgorithm: ConflictAlgorithm.ignore);
    if (result != null) await _putResult(txn, result);
    if (day != null) await _putDay(txn, day);
  });

  /// When the last answer on the sheet of [quiz] was given.
  Future<DateTime?> lastAnswer(String quiz) async {
    final at = (await _user.rawQuery('SELECT max(at) AS at FROM answers WHERE quiz = ?', [quiz])).first['at'] as int?;
    return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  Future<void> clearAnswers(String quiz) => _user.delete('answers', where: 'quiz = ?', whereArgs: [quiz]);

  /// The quizzes whose sheet is of a later try than their result.
  Future<Set<String>> retaken() async => {for (final r in await _user.rawQuery('SELECT quiz FROM results WHERE $_later')) r['quiz']! as String};

  Future<Map<String, QuizResult>> results() async => {
    for (final r in await _user.query('results'))
      r['quiz']! as String: QuizResult(
        quiz: r['quiz']! as String,
        right: r['right']! as int,
        wrong: r['wrong']! as int,
        left: r['blank']! as int,
        at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
      ),
  };

  /// Keeps the first result of a quiz, and the [day] if it makes that count; a
  /// later one changes nothing.
  Future<void> putResult(QuizResult r, {String? day}) => _user.transaction((txn) async {
    await _putResult(txn, r);
    if (day != null) await _putDay(txn, day);
  });

  static Future<void> _putResult(DatabaseExecutor db, QuizResult r) =>
      db.insert('results', {'quiz': r.quiz, 'right': r.right, 'wrong': r.wrong, 'blank': r.left, 'at': r.at.millisecondsSinceEpoch}, conflictAlgorithm: ConflictAlgorithm.ignore);

  /// Right and wrong first answers by subject.
  Future<List<SubjectScore>> subjectScores() async {
    final rows = await _user.rawQuery('SELECT subject, sum(mark = 1) AS r, sum(mark = 0) AS w FROM firsts WHERE mark >= 0 GROUP BY subject');
    return [for (final r in rows) (subject: r['subject']! as String, right: r['r']! as int, wrong: r['w']! as int)];
  }

  Future<List<Saved>> saved() async => [
    for (final r in await _user.query('saved', orderBy: 'at DESC'))
      Saved(
        kind: r['kind']! as String,
        id: r['id']! as String,
        edition: r['edition']! as String,
        body: (jsonDecode(r['body']! as String) as Map).cast<String, Object?>(),
        at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
      ),
  ];

  Future<void> putSaved(Saved s) =>
      _user.insert('saved', {'kind': s.kind, 'id': s.id, 'edition': s.edition, 'body': jsonEncode(s.body), 'at': s.at.millisecondsSinceEpoch}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> removeSaved(String kind, String id) => _user.delete('saved', where: 'kind = ? AND id = ?', whereArgs: [kind, id]);

  Future<Map<String, List<String>>> sheets() async => {for (final r in await _user.query('sheets')) r['quiz']! as String: (jsonDecode(r['questions']! as String) as List).cast<String>()};

  Future<void> putSheet(String quiz, List<String> questions) => _user.insert('sheets', {'quiz': quiz, 'questions': jsonEncode(questions)}, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The day the app was first used, which is [today] when nothing is noted.
  Future<DateTime> firstDay(DateTime today) async {
    final rows = await _user.query('start');
    final known = rows.isEmpty ? null : DateTime.tryParse('${rows.first['day']}T00:00:00Z');
    if (known == null) await _user.insert('start', {'day': _day(today)});
    return known ?? today;
  }

  Future<Set<String>> days() async => {for (final r in await _user.query('days')) r['day']! as String};

  Future<void> putDay(String day) => _putDay(_user, day);

  static Future<void> _putDay(DatabaseExecutor db, String day) => db.insert('days', {'day': day}, conflictAlgorithm: ConflictAlgorithm.ignore);

  // ---- Notes the app keeps for itself

  Future<String?> meta(String key) async {
    final rows = await _content.query('meta', columns: ['v'], where: 'k = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['v']! as String;
  }

  Future<void> setMeta(String key, String? value) async {
    final batch = _content.batch();
    _putMeta(batch, key, value);
    await batch.commit(noResult: true);
  }

  static void _putMeta(Batch batch, String key, String? value) =>
      value == null ? batch.delete('meta', where: 'k = ?', whereArgs: [key]) : batch.insert('meta', {'k': key, 'v': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  /// Bytes the editions take on the phone.
  Future<int> size() async {
    final pages = (await _content.rawQuery('PRAGMA page_count')).first.values.first! as int;
    final size = (await _content.rawQuery('PRAGMA page_size')).first.values.first! as int;
    return pages * size;
  }
}
