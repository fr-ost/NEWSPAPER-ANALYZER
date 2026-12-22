import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/search_text.dart';
import 'models.dart';

/// An edition as the archive lists it: known from the index, and perhaps
/// also on the phone.
class EditionInfo {
  const EditionInfo({required this.key, required this.date, required this.stories, required this.mcqs, required this.weekly, required this.weeklyMcqs, required this.headlines, required this.stored});

  final String key;
  final DateTime date;
  final int stories;
  final int mcqs;
  final bool weekly;

  /// Questions of the weekly revision, once the edition is on the phone.
  final int weeklyMcqs;
  final List<String> headlines;

  /// The whole edition is on the phone.
  final bool stored;

  bool get extra => editionSeq(key) > 0;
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
  static Future<Store> open({required DatabaseFactory factory, String? folder, bool shared = true}) async {
    Future<Database> file(String name, List<String> schema) async {
      final path = folder == null ? inMemoryDatabasePath : p.join(folder, name);
      Future<Database> open() => factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: _version,
          singleInstance: shared && folder != null,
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
    final rows = await _content.rawQuery('SELECT key, day, stories, mcqs, weekly, weekly_mcqs, headlines, body IS NOT NULL AS stored FROM editions ORDER BY day DESC, seq ASC');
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
          stored: r['stored'] == 1,
        ),
    ];
  }

  static Uint8List _pack(String json) => Uint8List.fromList(gzip.encode(utf8.encode(json)));
  static Edition _unpack(Object? body) => Edition.fromJson(jsonDecode(utf8.decode(gzip.decode(body! as Uint8List))));

  Future<Edition?> edition(String key) async {
    final rows = await _content.query('editions', columns: ['body'], where: 'key = ? AND body IS NOT NULL', whereArgs: [key]);
    return rows.isEmpty ? null : _unpack(rows.first['body']);
  }

  /// The newest edition on the phone that has the story [id].
  Future<String?> editionWith(String id) async {
    final rows = await _content.query('stories', columns: ['edition'], where: 'id = ?', whereArgs: [id], orderBy: 'ord DESC', limit: 1);
    return rows.firstOrNull?['edition'] as String?;
  }

  /// All editions on the phone of [month] (yyyy-MM), newest first.
  Future<List<Edition>> month(String month) async {
    final rows = await _content.query('editions', columns: ['body'], where: 'day LIKE ? AND body IS NOT NULL', whereArgs: ['$month-%'], orderBy: 'day DESC, seq ASC');
    // Up to 31 editions: too much to unpack between two frames.
    return _unpackAll([for (final r in rows) r['body']]);
  }

  static Future<List<Edition>> _unpackAll(List<Object?> bodies) => Isolate.run(() => [for (final b in bodies) _unpack(b)]);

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
  /// in vain after [before]. A list without marks doesn't say what has
  /// changed: then the days from [rewritten] on are asked for again.
  Future<List<({String key, String? hash})>> wanted(int limit, {required DateTime before, required DateTime rewritten}) async {
    final rows = await _content.rawQuery(
      '''
      SELECT key, feed_hash FROM editions
      WHERE listed = 1 AND tried <= ? AND (body IS NULL OR CASE WHEN feed_hash IS NULL THEN day >= ? ELSE feed_hash IS NOT hash END)
      ORDER BY day DESC, seq ASC LIMIT ?''',
      [before.millisecondsSinceEpoch, _day(rewritten), limit],
    );
    return [for (final r in rows) (key: r['key']! as String, hash: r['feed_hash'] as String?)];
  }

  Future<void> setTried(String key, DateTime at) => _content.update('editions', {'tried': at.millisecondsSinceEpoch}, where: 'key = ?', whereArgs: [key]);

  /// Takes over the feed's list, with the notes in [meta] that belong to it.
  /// An edition that is already on the phone keeps what its own text says,
  /// and one the list no longer names stays.
  Future<void> putIndex(FeedIndex index, {Map<String, String?> meta = const {}}) => _content.transaction((txn) async {
    final batch = txn.batch();
    for (final e in index.entries) {
      batch.rawInsert('INSERT OR IGNORE INTO editions(key, day, seq, stories, mcqs, weekly, headlines) VALUES(?,?,?,?,?,?,?)', _row(e));
      batch.rawUpdate('UPDATE editions SET stories = ?, mcqs = ?, weekly = ?, headlines = ? WHERE key = ? AND body IS NULL', [e.stories, e.mcqs, e.weekly ? 1 : 0, jsonEncode(e.headlines), e.key]);
      batch.rawUpdate('UPDATE editions SET listed = 1, feed_hash = ?, tried = 0 WHERE key = ? AND (listed = 0 OR feed_hash IS NOT ?)', [e.hash, e.key, e.hash]);
    }
    for (final MapEntry(:key, :value) in meta.entries) {
      _putMeta(batch, key, value);
    }
    await batch.commit(noResult: true);
  });

  static List<Object?> _row(IndexEntry e) => [e.key, _day(e.date), editionSeq(e.key), e.stories, e.mcqs, e.weekly ? 1 : 0, jsonEncode(e.headlines)];

  /// Stores [edition], whose text is [body], in place of an older version.
  /// [hash] is of the file as it came.
  Future<void> putEdition(Edition edition, String body, {String? hash}) => putEditions([(edition, body)], hash: hash);

  /// Several at once, or none if one fails.
  Future<void> putEditions(List<(Edition, String)> editions, {String? hash}) async {
    assert(hash == null || editions.length == 1);
    if (editions.isEmpty) return;
    await _content.transaction((txn) async {
      final batch = txn.batch();
      for (final (e, body) in editions) {
        batch.rawInsert('INSERT OR IGNORE INTO editions(key, day, seq, stories, mcqs, weekly, headlines) VALUES(?,?,?,0,0,0,?)', [e.key, _day(e.date), e.seq, '[]']);
        batch.update(
          'editions',
          {
            'stories': e.stories.length,
            'mcqs': e.mcqs.length,
            'weekly': e.weekly == null ? 0 : 1,
            'weekly_mcqs': e.weekly?.mcqs.length ?? 0,
            'headlines': jsonEncode([for (final s in e.stories.take(3)) s.headline]),
            'body': _pack(body),
            'hash': hash ?? fileHash(utf8.encode(body)),
          },
          where: 'key = ?',
          whereArgs: [e.key],
        );
        batch.delete('stories', where: 'edition = ?', whereArgs: [e.key]);
        for (final (i, s) in e.stories.take(100).indexed) {
          batch.insert('stories', {
            'ord': _ord(e, i),
            'edition': e.key,
            'id': s.id,
            'headline': s.headline,
            // With separators at both ends, so ",id," finds a whole id.
            'subjects': ',${s.subjects.map((x) => x.id).join(',')},',
            'search': SearchText(s.texts.join('\n')).text,
          });
        }
      }
      await batch.commit(noResult: true);
    });
    // Where the answer key was corrected, the reader's first answers are
    // marked again. Finished quizzes keep their result.
    final batch = _user.batch();
    for (final (e, _) in editions) {
      for (final q in [...e.mcqs, ...?e.weekly?.mcqs]) {
        batch.rawUpdate('UPDATE firsts SET mark = (choice = ?) WHERE question = ? AND choice >= 0', [q.answer, q.id]);
      }
    }
    await batch.commit(noResult: true);
  }

  /// The number of the story at [place] in [e]: the later the day the higher,
  /// and within a day the morning edition and its first story highest.
  static int _ord(Edition e, int place) => (e.date.year * 10000 + e.date.month * 100 + e.date.day) * 100000 + (999 - e.seq) * 100 + 99 - place;

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  // ---- Search

  /// The stories that contain every one of [words] (see searchWords) and are
  /// about [subject], newest first.
  Future<List<Hit>> search(List<String> words, {String? subject, int limit = 60, int offset = 0}) async {
    final where = <String>[], args = <Object?>[];
    for (final w in words) {
      where.add('instr(search, ?) > 0');
      args.add(w);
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

  Future<void> putRead(String edition, String story, DateTime at) =>
      _user.insert('reads', {'edition': edition, 'story': story, 'at': at.millisecondsSinceEpoch}, conflictAlgorithm: ConflictAlgorithm.ignore);

  /// The answers given in every quiz: quiz id → question id → choice.
  Future<Map<String, Map<String, int>>> answers() async {
    final out = <String, Map<String, int>>{};
    for (final r in await _user.query('answers', columns: ['quiz', 'question', 'choice'])) {
      (out[r['quiz']! as String] ??= {})[r['question']! as String] = r['choice']! as int;
    }
    return out;
  }

  /// Notes the answer, and for the subject's score only the first one ever
  /// given to this question. [mark] is 1 right, 0 wrong, -1 left blank.
  Future<void> putAnswer(String quiz, Mcq question, int choice, {required int mark, required DateTime at}) => _user.transaction((txn) async {
    final ms = at.millisecondsSinceEpoch;
    await txn.insert('answers', {'quiz': quiz, 'question': question.id, 'choice': choice, 'at': ms}, conflictAlgorithm: ConflictAlgorithm.replace);
    await txn.insert('firsts', {'question': question.id, 'subject': question.subject.id, 'choice': choice, 'mark': mark, 'at': ms}, conflictAlgorithm: ConflictAlgorithm.ignore);
  });

  Future<void> clearAnswers(String quiz) => _user.delete('answers', where: 'quiz = ?', whereArgs: [quiz]);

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

  /// Keeps the first result of a quiz; a later one changes nothing.
  Future<void> putResult(QuizResult r) =>
      _user.insert('results', {'quiz': r.quiz, 'right': r.right, 'wrong': r.wrong, 'blank': r.left, 'at': r.at.millisecondsSinceEpoch}, conflictAlgorithm: ConflictAlgorithm.ignore);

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

  Future<void> putDay(String day) => _user.insert('days', {'day': day}, conflictAlgorithm: ConflictAlgorithm.ignore);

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
