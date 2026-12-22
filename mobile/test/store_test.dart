import 'dart:convert';

import 'package:bcs_daily_news/core/search_text.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/data.dart';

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
    });
  });

  group('library', () {
    late Library library;
    late Edition edition;
    var now = DateTime(2026, 12, 22, 9);

    setUp(() async {
      now = DateTime(2026, 12, 22, 9);
      await fill(store);
      library = Library(store, clock: () => now);
      await library.load();
      edition = library.latest!;
    });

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
      final scores = await library.subjectScores();
      expect(scores.fold(0, (n, s) => n + s.wrong), 1);
      expect(scores.fold(0, (n, s) => n + s.right), quiz.questions.length - 1);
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
