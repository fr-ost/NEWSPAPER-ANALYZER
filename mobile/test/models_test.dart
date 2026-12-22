import 'dart:convert';
import 'dart:io';

import 'package:bcs_daily_news/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/data.dart';

void main() {
  final seed = jsonDecode(File('assets/seed/editions.json').readAsStringSync()) as Map;
  final raw = seedEditions;

  test('every bundled edition parses in full', () {
    for (final j in raw) {
      final e = Edition.fromJson(j);
      expect(e.stories.length, (j['stories']! as List).length, reason: e.key);
      expect(e.mcqs.length, (j['mcqs']! as List).length, reason: e.key);
      expect(e.weekly != null, j['weekly'] != null, reason: e.key);
      for (final (i, s) in e.stories.indexed) {
        final r = (j['stories']! as List)[i] as Map;
        expect(s.headline, r['headline']);
        expect(s.facts.length, (r['facts']! as List).length);
        expect(s.sources.length, (r['sources']! as List).length, reason: '${e.key} ${s.id}');
        expect(s.subjects, isNotEmpty);
      }
    }
    final index = FeedIndex.fromJson(seed['index']);
    expect(index.entries.map((e) => e.key), [for (final j in raw) j['key']]);
  });

  test('a damaged part is dropped, never the edition', () {
    final j = jsonDecode(jsonEncode(raw.first)) as Map<String, Object?>;
    final stories = j['stories']! as List;
    final n = stories.length;
    (stories[0] as Map)['facts'] = 'x';
    (stories[0] as Map)['sources'] = [
      {'url': 'javascript:alert(1)'},
      {'url': 'file:///etc/passwd'},
      5,
      {'name': 'A', 'url': 'https://a.example/x'},
    ];
    stories.add({'id': 5});
    stories.add(null);
    stories.add(stories[0]);
    j['mcqs'] = [
      {
        'question': 'q',
        'options': ['a', 'b', 'c', 'd'],
        'answer': 4,
      },
      {
        'question': 'q',
        'options': ['a', 'a', 'c', 'd'],
        'answer': 0,
      },
      {
        'question': 'q',
        'options': ['a', 'b', 'c', 'd'],
        'answer': '1',
      },
      {
        'question': 'q',
        'options': ['a', 'b', 'c', 'd'],
        'answer': 1,
      },
    ];
    j['weekly'] = [];
    j['notes'] = 3;
    final e = Edition.fromJson(j);
    expect(e.stories.length, n);
    expect(e.stories.first.facts, isEmpty);
    expect(e.stories.first.sources.map((s) => s.uri.toString()), ['https://a.example/x']);
    expect(e.mcqs.length, 1);
    expect(e.weekly, isNull);
  });

  test('what cannot be read is refused', () {
    expect(() => Edition.fromJson(null), throwsFormatException);
    expect(() => Edition.fromJson({'key': '2026-12-22', 'stories': []}), throwsFormatException);
    expect(() => Edition.fromJson({...raw.first, 'key': '../x'}), throwsFormatException);
    expect(() => Edition.fromJson(raw.first, expectedKey: '2020-01-01'), throwsFormatException);
    expect(() => Edition.fromJson({...raw.first, 'schema': 2}), throwsA(isA<NewerSchemaException>()));
    expect(() => FeedIndex.fromJson({'schema': 1}), throwsFormatException);
  });

  test('links are http(s) with a host and nothing hidden', () {
    expect(webUri('https://bdnews24.com/a?b=c')?.host, 'bdnews24.com');
    for (final bad in ['http:///x', 'intent://x#Intent;end', 'https://user:pw@evil.example/', 'tel:123', 'https://', 42, null, 'https://a.example/\u202Etxt']) {
      expect(webUri(bad), isNull, reason: '$bad');
    }
  });

  test('invisible control characters are taken out, Bengali joiners stay', () {
    final e = Edition.fromJson({
      ...raw.first,
      'stories': [
        {'id': 'a', 'headline': 'র\u200D্যাব \u202Eabc\u0000', 'what_happened': 'x'},
      ],
    });
    expect(e.stories.first.headline, 'র\u200D্যাব  abc');
  });

  test('editions sort by day, then extra number', () {
    final keys = ['2026-12-22-m10', '2026-12-21', '2026-12-22-m2', '2026-12-22']..sort(compareEditions);
    expect(keys, ['2026-12-21', '2026-12-22', '2026-12-22-m2', '2026-12-22-m10']);
    expect([isEditionKey('2026-12-22'), isEditionKey('2026-13-22'), isEditionKey('2026-12-22-m1'), isEditionKey('2026-12-22/..')], [true, false, true, false]);
  });

  test('a question keeps its id when its number moves', () {
    final q = Map<String, Object?>.of((raw.first['mcqs']! as List).first as Map<String, Object?>);
    expect(Mcq.parse(q)!.id, Mcq.parse({...q, 'n': 9, 'explanation': 'other'})!.id);
    expect(stableId('abc'), isNot(stableId('acb')));
    expect(stableId('ক').length, 16);
  });
}
