import 'dart:convert';
import 'dart:io';

import 'package:bcs_daily_news/boot.dart';
import 'package:bcs_daily_news/core/search_text.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/domain/revision.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/data.dart';

/// An app with these [editions] in it.
class _Packed extends CachingAssetBundle {
  _Packed(this.editions);
  final List<Map<String, Object?>> editions;

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(utf8.encode(jsonEncode({'editions': editions.map(jsonEncode).toList()})));
}

void main() {
  late Store store;
  setUp(() async => store = await memoryStore());
  tearDown(() => store.close());

  test('an edition comes back as it went in', () async {
    await fill(store);
    final list = await store.editions();
    expect([for (final e in list) e.key], [for (final j in seedEditions) j['key']]);
    expect(list.every((e) => e.stored), isTrue);
    for (final j in seedEditions) {
      final e = (await store.edition(j['key']! as String))!;
      expect(e.stories.map((s) => s.whatHappened), [for (final s in j['stories']! as List) (s as Map)['what_happened']]);
    }
    expect(await store.edition('2020-01-01'), isNull);
  });

  test('a rewritten edition replaces the old one, also in the search', () async {
    final j = seedEditions.first;
    await fill(store);
    final word = searchWords('অভূতপূর্ব');
    expect(await store.search(word), isEmpty);
    final changed = {
      ...j,
      'stories': [
        {...((j['stories']! as List).first as Map).cast<String, Object?>(), 'headline': 'অভূতপূর্ব সংবাদ'},
      ],
    };
    await store.putEdition(Edition.fromJson(changed), jsonEncode(changed));
    expect((await store.edition(j['key']! as String))!.stories.length, 1);
    expect((await store.search(word)).single.headline, 'অভূতপূর্ব সংবাদ');
    expect(await store.hashOf(j['key']! as String), fileHash(utf8.encode(jsonEncode(changed))));
  });

  test('a new version of the app brings its editions and corrections, and undoes none', () async {
    Map<String, Object?> file(int place, int rev, String headline) => {
      ...seedEditions[place],
      'rev': rev,
      'stories': [
        {...((seedEditions[place]['stories']! as List).first as Map).cast<String, Object?>(), 'headline': headline},
      ],
    };
    Future<void> onPhone(Map<String, Object?> j) => store.putEdition(Edition.fromJson(j), jsonEncode(j));
    Future<List<String?>> headlines() async => [for (final j in seedEditions.take(4)) (await store.edition(j['key']! as String))?.stories.first.headline];

    await onPhone(file(0, 1, 'ভুল'));
    await onPhone(file(1, 3, 'পরে ঠিক করা'));
    await onPhone(file(2, 1, 'যেমন এসেছে'));
    final app = _Packed([file(0, 2, 'ঠিক'), file(1, 2, 'আগের'), file(2, 1, 'অন্য লেখা'), file(3, 1, 'নতুন')]);
    await plant(store, app, build: 2);
    expect(await headlines(), ['ঠিক', 'পরে ঠিক করা', 'যেমন এসেছে', 'নতুন']);

    // Once for each version of the app.
    await onPhone(file(0, 1, 'ভুল'));
    await plant(store, app, build: 2);
    expect((await headlines()).first, 'ভুল');
    await plant(store, app, build: 3);
    expect((await headlines()).first, 'ঠিক');
  });

  test('begun afresh, the editions are gone and what the reader did is there', () async {
    final folder = await Directory.systemTemp.createTemp('afresh');
    addTearDown(() => folder.delete(recursive: true));
    Future<Store> open({bool afresh = false}) => Store.open(factory: databaseFactoryFfiNoIsolate, folder: folder.path, afresh: afresh);
    var phone = await open();
    await fill(phone);
    final library = Library(phone, clock: () => DateTime.utc(2026, 12, 22, 3));
    await library.load();
    final quiz = Quiz.daily(library.latest!)!;
    await library.answer(quiz, quiz.questions.first, 1);
    await phone.close();
    phone = await open(afresh: true);
    addTearDown(phone.close);
    expect(await phone.stored(), isEmpty);
    await fill(phone);
    final again = Library(phone, clock: () => DateTime.utc(2026, 12, 22, 3));
    await again.load();
    expect(again.isOpen(quiz) || again.isDone(quiz), isTrue);
  });

  group('search', () {
    setUp(() => fill(store));

    test('finds digits and letters however they are typed', () async {
      final bn = await store.search(searchWords('৫৩ শতাংশ'));
      final en = await store.search(searchWords('53 শতাংশ'));
      expect(bn, isNotEmpty);
      expect(en.map((h) => h.story), bn.map((h) => h.story));
      final one = await store.search(searchWords('বিলি\u09DFন'));
      final two = await store.search(searchWords('বিলি\u09AF\u09BCন'));
      expect(one, isNotEmpty);
      expect(two.map((h) => h.story), one.map((h) => h.story));
    });

    test('finds a name in both scripts, and no letters inside another word', () async {
      expect(searchWords('IMF-এর'), [' imf|আইএমএফ', 'এর']);
      expect(searchWords('আইএমএফ'), ['আইএমএফ| imf ']);
      expect(searchWords('World Bank'), searchWords('বিশ্বব্যাংক'));
      for (final group in ['G20', 'g-20', 'জি২০', 'জি-২০']) {
        expect(searchWords(group), [' g20 | g 20 |জি20| জি 20 ']);
      }
      for (final summit in ['COP31', 'cop 31', 'কপ৩১', 'কপ-৩১']) {
        expect(searchWords(summit), [' cop31 | cop 31 |কপ31| কপ 31 ']);
      }
      expect(searchWords('একনেক'), searchWords('ECNEC'));
      expect(searchWords('world b'), hasLength(2));
      // JD, though জেড is a letter too; and words that only begin like one.
      expect(searchWords('জেডি'), ['জেডি| jd ']);
      expect(searchWords('এলাকা জেলা বিএ'), ['এলাকা', 'জেলা', 'বিএ| ba ']);

      const heads = {
        'a': 'IMF-এর শর্ত',
        'b': 'আইএমএফের শর্ত',
        'c': 'Thai বাজার',
        'd': 'AI আইন',
        'e': 'বিশ্ব ব্যাংকের তহবিল',
        'f': 'UN দিবস',
        'g': 'Airport চালু',
        'h': 'Unredacted নথি',
        'i': 'জি-৭-এর বৈঠক',
        'j': 'জি৭ জোটে কানাডা',
        'k': 'এলপিজি ৭ টাকা',
        'l': 'ফাইভ-জি ৭০ জেলায়',
      };
      final edition = jsonEncode({
        'schema': 1,
        'key': '2026-12-30',
        'date': '2026-12-30',
        'stories': [
          for (final MapEntry(:key, :value) in heads.entries) {'id': key, 'headline': value, 'what_happened': 'কিছু ঘটেছে।', 'syllabus': 'বৈশ্বিক সমস্যা: মাদক ও ক্ষুধা'},
        ],
      });
      await store.putEdition(Edition.fromJson(jsonDecode(edition)), edition);
      Future<String> found(String query) async => [
        for (final h in await store.search(searchWords(query), limit: 200))
          if (h.edition == '2026-12-30') h.story,
      ].join();
      expect(await found('imf'), 'ab');
      expect(await found('আইএমএফ শর্ত'), 'ab');
      // What is typed may be the beginning of a word, what is added is whole.
      expect(await found('ai'), 'dg');
      expect(await found('এআই'), 'd');
      expect(await found('World bank'), 'e');
      expect(await found('জাতিসংঘ'), 'f');
      expect(await found('unr'), 'h');
      expect(await found('hai'), '');
      for (final group in ['G7', 'G-7', 'জি৭', 'জি-৭']) {
        expect(await found(group), 'ij', reason: group);
      }
      // The syllabus topic names what the story may have nothing to do with.
      expect(await found('মাদক'), '');
    });

    test('all words must be there, newest first, by subject', () async {
      final all = await store.search([], limit: 200);
      expect(all.length, seedEditions.fold<int>(0, (n, e) => n + (e['stories']! as List).length));
      expect(all.first.edition, seedEditions.first['key']);
      final economy = await store.search([], subject: 'economy');
      expect(economy, isNotEmpty);
      expect(economy.length, lessThan(all.length));
      expect(await store.search(searchWords('বাংলাদেশ নেইএমনশব্দ')), isEmpty);
      expect(await store.search(searchWords("%' OR 1=1 --")), isNot(hasLength(all.length)));
    });

    test('marks the place in the original text', () {
      const text = 'নিট ৪৬,০১৯ কোটি টাকা, ৪.৭ বিলি\u09DFন';
      final spans = SearchText(text).find(searchWords('46019 বিলি\u09AF\u09BCন'));
      expect([for (final s in spans) text.substring(s.start, s.end)], ['৪৬,০১৯', 'বিলি\u09DFন']);
      const both = 'IMF ও আইএমএফের, thimf';
      expect([for (final s in SearchText(both).find(searchWords('Imf'))) both.substring(s.start, s.end)], ['IMF', 'আইএমএফ']);
      const ai = 'AI, AI ও Airport, এআই; AI';
      expect([for (final s in SearchText(ai).find(searchWords('এআই'))) (s.start, ai.substring(s.start, s.end))], [(0, 'AI'), (4, 'AI'), (18, 'এআই'), (23, 'AI')]);
    });
  });

  group('library', () {
    late Directory folder;
    late Library library;
    late Edition edition;
    var now = DateTime(2026, 12, 22, 9);

    setUp(() async {
      now = DateTime(2026, 12, 22, 9);
      await store.close();
      folder = await Directory.systemTemp.createTemp('library');
      store = await Store.open(factory: databaseFactoryFfiNoIsolate, folder: folder.path, shared: false);
      await fill(store);
      library = Library(store, clock: () => now);
      await library.load();
      edition = library.latest!;
    });
    tearDown(() => folder.delete(recursive: true));

    Future<Library> reopened() async {
      final l = Library(store, clock: () => now);
      await l.load();
      return l;
    }

    test('starts with the newest morning edition', () {
      expect(edition.key, '2026-12-22');
      expect(library.streak.current, 0);
    });

    test('a finished quiz gives a result, counts the day and survives a restart', () async {
      final quiz = Quiz.daily(edition)!;
      for (final (i, q) in quiz.questions.indexed) {
        expect(library.result(quiz.id), isNull);
        await library.answer(quiz, q, i == 0 ? q.answer : blank);
      }
      final again = await reopened();
      expect(again.result(quiz.id)!.right, 1);
      expect(again.result(quiz.id)!.left, quiz.questions.length - 1);
      expect(again.streak.doneToday, isTrue);
      expect(again.answers(quiz.id).length, quiz.questions.length);
    });

    test('an answer can\'t be changed, and a retake keeps the first result', () async {
      final quiz = Quiz.daily(edition)!;
      final q = quiz.questions.first;
      final wrong = (q.answer + 1) % 4;
      await library.answer(quiz, q, wrong);
      await library.answer(quiz, q, q.answer);
      expect(library.answers(quiz.id)[q.id], wrong);
      for (final x in quiz.questions.skip(1)) {
        await library.answer(quiz, x, x.answer);
      }
      await library.retake(quiz);
      for (final x in quiz.questions) {
        await library.answer(quiz, x, x.answer);
      }
      expect(library.result(quiz.id)!.wrong, 1);
      final scores = library.scores;
      expect(scores.fold(0, (n, s) => n + s.wrong), 1);
      expect(scores.fold(0, (n, s) => n + s.right), quiz.questions.length - 1);
    });

    /// The newest edition again with other contents, as text.
    String corrected(void Function(Map<String, Object?> e) change) {
      final e = (jsonDecode(seedTexts.first) as Map).cast<String, Object?>();
      change(e);
      return jsonEncode(e);
    }

    Future<void> comes(Library l, String text) async {
      await store.putEdition(Edition.fromJson(jsonDecode(text)), text);
      await l.refresh();
    }

    Future<void> file(String name, String sql, [List<Object?>? args]) async {
      final db = await databaseFactoryFfiNoIsolate.openDatabase('${folder.path}/$name', options: OpenDatabaseOptions(singleInstance: false));
      await db.execute(sql, args);
      await db.close();
    }

    test('a full phone: an answer that can\'t be kept says so, and leaves nothing half done', () async {
      await file(Store.userFile, "CREATE TRIGGER full BEFORE INSERT ON results BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END");
      final quiz = Quiz.daily(edition)!, last = quiz.questions.last;
      for (final q in quiz.questions) {
        await (q == last ? expectLater(library.answer(quiz, q, q.answer), throwsA(isA<DatabaseException>())) : library.answer(quiz, q, q.answer));
      }
      // It stands as long as the app does.
      expect(library.result(quiz.id)!.right, quiz.questions.length);
      // Then the last question is open again: no answer without its result.
      final again = await reopened();
      expect((again.isDone(quiz), again.isOpen(quiz), again.answers(quiz.id).containsKey(last.id), again.streak.doneToday), (false, true, false, false));
      await file(Store.userFile, 'DROP TRIGGER full');
      await again.answer(quiz, last, last.answer);
      expect((await reopened()).result(quiz.id)!.right, quiz.questions.length);
    });

    test('a full phone: what can\'t be saved isn\'t shown as saved', () async {
      await file(Store.userFile, "CREATE TRIGGER full BEFORE INSERT ON saved BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END");
      final s = edition.stories.first;
      await expectLater(library.toggleSaved(kind: Saved.story, id: s.id, edition: edition.key, body: s.raw), throwsA(isA<DatabaseException>()));
      expect(library.isSaved(Saved.story, s.id), isFalse);
    });

    test('an edition whose text is damaged is as one that isn\'t here', () async {
      await file(Store.contentFile, "UPDATE editions SET body = ? WHERE key = '2026-12-22'", [Uint8List(4000)]);
      final l = await reopened();
      expect(l.latest!.key, '2026-12-21');
      expect(l.info('2026-12-22')!.stored, isFalse);
      expect(await store.stored(), isNot(contains('2026-12-22')));
      await file(Store.contentFile, "UPDATE editions SET body = ? WHERE key = '2026-12-10'", [Uint8List(4000)]);
      expect((await store.month('2026-12')).map((e) => e.key), allOf(isNot(contains('2026-12-10')), contains('2026-12-09')));
      expect(await store.stored(), isNot(contains('2026-12-10')));
      // The feed gives them again.
      final host = FakeHost('raw.example')..publish(seedTexts, '2026-12-22T02:00:40Z');
      final r = await FeedSync(store, clientOf([host]), clock: () => DateTime.utc(2026, 12, 22, 3)).run(pulled: true);
      expect(r.fresh, ['2026-12-22', '2026-12-10']);
    });

    test('a quiz is done when the only open question is taken out', () async {
      final quiz = Quiz.daily(edition)!;
      for (final q in quiz.questions.take(quiz.questions.length - 1)) {
        await library.answer(quiz, q, q.answer);
      }
      expect(library.isDone(quiz), isFalse);
      now = DateTime(2026, 12, 23, 9);
      await comes(library, corrected((e) => (e['mcqs']! as List).removeLast()));
      expect(library.result(quiz.id)!.right, quiz.questions.length - 1);
      // The day is the one on which it was answered.
      expect(library.days, {'2026-12-22'});
      final again = await reopened();
      expect(again.result(quiz.id)!.right, quiz.questions.length - 1);
      expect(again.days, {'2026-12-22'});
    });

    test('a corrected answer key marks the first try again, not a later one', () async {
      final quiz = Quiz.daily(edition)!, q = quiz.questions.first, right = (q.answer + 1) % 4;
      final other = corrected((e) => ((e['mcqs']! as List).first as Map)['answer'] = right);
      for (final x in quiz.questions) {
        await library.answer(quiz, x, x == q ? right : x.answer);
      }
      expect(library.result(quiz.id)!.wrong, 1);
      await comes(library, other);
      expect((library.result(quiz.id)!.right, library.result(quiz.id)!.wrong), (quiz.questions.length, 0));
      expect(library.isRetaken(quiz), isFalse);
      expect((await reopened()).result(quiz.id)!.wrong, 0);
      // Back to the old key, after a second try that has the old answer.
      now = now.add(const Duration(minutes: 5));
      await library.retake(quiz);
      for (final x in quiz.questions) {
        await library.answer(quiz, x, x.answer);
      }
      expect((library.isRetaken(quiz), (await reopened()).isRetaken(quiz)), (true, true));
      await comes(library, seedTexts.first);
      expect(library.result(quiz.id)!.wrong, 0, reason: 'that sheet is gone; its result stays as it was');
    });

    test('the key is corrected while the quiz is open: what is right now counts', () async {
      final quiz = Quiz.daily(edition)!, q = quiz.questions.first, right = (q.answer + 1) % 4;
      await comes(library, corrected((e) => ((e['mcqs']! as List).first as Map)['answer'] = right));
      expect(library.corrected(quiz).questions.first.answer, right);
      await library.answer(quiz, q, right);
      expect(library.scores.single.right, 1);
    });

    for (final id in ['daily:2026-12-21', 'weekly:2026-12-18', 'monthly:2026-12']) {
      test('the same while an older quiz is open: $id', () async {
        now = DateTime.utc(2027, 1, 1, 4);
        final quiz = (await library.quiz(id))!, n = quiz.questions.length, q = quiz.questions.last, right = (q.answer + 1) % 4;
        for (final x in quiz.questions.take(n - 1)) {
          await library.answer(quiz, x, x.answer);
        }
        // As a round of the feed does it: stored, then the library is told.
        for (final t in seedTexts) {
          if (!Edition.fromJson(jsonDecode(t)).questions.any((x) => x.id == q.id)) continue;
          final other = jsonEncode(jsonDecode(t, reviver: (_, v) => v is Map && v['question'] == q.raw['question'] ? {...v, 'answer': right} : v));
          await store.putEdition(Edition.fromJson(jsonDecode(other)), other);
        }
        await library.wake();
        expect(library.corrected(quiz).questions.last.answer, right);
        await library.answer(quiz, q, right);
        for (final l in [library, await reopened()]) {
          expect((l.result(id)!.right, l.result(id)!.wrong), (n, 0));
          expect(l.scores.fold(0, (sum, s) => sum + s.wrong), 0);
        }
      });
    }

    test('a quiz done before eight by a slow clock counts for the day of its edition', () async {
      now = DateTime.utc(2026, 12, 22, 1, 54);
      final quiz = Quiz.daily(edition)!;
      for (final q in quiz.questions) {
        await library.answer(quiz, q, q.answer);
      }
      expect(library.days, {'2026-12-22'});
      for (final hour in [1, 14]) {
        now = DateTime.utc(2026, 12, 22, hour, 55);
        expect(library.streak.doneToday, isTrue);
      }
      // Without its edition the day begins at eight.
      now = DateTime.utc(2026, 12, 23, 1, 54);
      expect(library.today, DateTime.utc(2026, 12, 22));
    });

    test('another try stays one, though the clock was ahead at the first', () async {
      final quiz = Quiz.daily(edition)!, n = quiz.questions.length;
      now = DateTime.utc(2026, 12, 22, 5);
      for (final q in quiz.questions) {
        await library.answer(quiz, q, (q.answer + 1) % 4);
      }
      now = DateTime.utc(2026, 12, 22, 4, 30);
      await library.retake(quiz);
      for (final q in quiz.questions) {
        await library.answer(quiz, q, q.answer);
      }
      final again = await reopened();
      expect(again.isRetaken(quiz), isTrue);
      // Else these answers would be taken for the first ones here.
      await comes(again, corrected((e) => ((e['mcqs']! as List).first as Map)['answer'] = (quiz.questions.first.answer + 2) % 4));
      expect((again.result(quiz.id)!.right, again.result(quiz.id)!.wrong), (0, n));
    });

    test('a month\'s quiz grows until the whole month is on the phone, then it keeps its questions', () async {
      const id = 'monthly:2026-12';
      Future<List<String>> asked(Library l) async => [for (final q in (await l.quiz(id))!.questions) q.id];
      final all = MonthRevision.of('2026-12', [for (final e in seedEditions) Edition.fromJson(e)]).questions.length;
      final phone = await memoryStore();
      addTearDown(phone.close);
      await fill(phone, without: 3);
      now = DateTime.utc(2027, 1, 2, 4);
      final l = Library(phone, clock: () => now);
      await l.load();
      final open = (await l.quiz(id))!;
      expect(open.questions.length, lessThan(all));
      await l.answer(open, open.questions[0], 0);
      // The rest comes while the reader is in it. January has begun.
      await fill(phone);
      final newYear = {...seedEditions.last, 'key': '2027-01-01', 'date': '2027-01-01'};
      await phone.putEdition(Edition.fromJson(newYear), jsonEncode(newYear));
      await l.wake();
      await l.answer(open, open.questions[1], 0);
      expect(await asked(l), hasLength(all));
      // From the next answer on the month's sheet is what it is.
      final whole = (await l.quiz(id))!;
      await l.answer(whole, whole.questions[0], 0);
      final other = corrected((e) => ((e['mcqs']! as List).last as Map)['question'] = 'একটি সংশোধিত প্রশ্ন?');
      await phone.putEdition(Edition.fromJson(jsonDecode(other)), other);
      await l.wake();
      final gone = Quiz.daily(edition)!.questions.last.id;
      expect(await asked(l), [
        for (final q in whole.questions)
          if (q.id != gone) q.id,
      ]);
    });

    test('a correction reaches what the reader has saved', () async {
      final s = edition.stories.first, q = edition.mcqs.first;
      await library.toggleSaved(kind: Saved.story, id: s.id, edition: edition.key, body: s.raw);
      await library.toggleSaved(kind: Saved.question, id: q.id, edition: edition.key, body: q.raw);
      await comes(
        library,
        corrected((e) {
          ((e['stories']! as List).first as Map)['headline'] = 'ঠিক করা শিরোনাম';
          ((e['mcqs']! as List).first as Map)['explanation'] = 'ঠিক করা ব্যাখ্যা';
        }),
      );
      for (final l in [library, await reopened()]) {
        expect(Story.parse(l.saved.firstWhere((x) => x.kind == Saved.story).body)!.headline, 'ঠিক করা শিরোনাম');
        expect(Mcq.parse(l.saved.firstWhere((x) => x.kind == Saved.question).body)!.explanation, 'ঠিক করা ব্যাখ্যা');
      }
    });

    test('a day with nothing but an extra edition shows that', () async {
      final extra = corrected(
        (e) => e
          ..['key'] = '2026-12-23-m1'
          ..['date'] = '2026-12-23'
          ..['kind'] = 'extra',
      );
      await comes(library, extra);
      expect(library.latest!.key, '2026-12-23-m1');
      expect(library.extras(library.latest!), isEmpty);
      await comes(
        library,
        corrected(
          (e) => e
            ..['key'] = '2026-12-23'
            ..['date'] = '2026-12-23',
        ),
      );
      expect(library.latest!.key, '2026-12-23');
      expect(library.extras(library.latest!).single.key, '2026-12-23-m1');
    });

    test('reading counts the day only when the edition has no quiz', () async {
      await library.markRead(edition, edition.stories.first);
      expect(library.streak.doneToday, isFalse);
      final none = (await library.edition('2026-12-12'))!;
      expect(none.mcqs, isEmpty);
      await library.markRead(none, none.stories.first);
      expect(library.streak.doneToday, isTrue);
      expect((await reopened()).readCount(edition), 1);
    });

    test('a saved story outlives its edition', () async {
      final s = edition.stories.first;
      expect(await library.toggleSaved(kind: 'story', id: s.id, edition: edition.key, body: s.raw), isTrue);
      final kept = (await reopened()).saved.single;
      expect(Story.parse(kept.body)!.headline, s.headline);
      expect(await library.toggleSaved(kind: 'story', id: s.id, edition: edition.key, body: s.raw), isFalse);
      expect((await reopened()).saved, isEmpty);
    });
  });
}
