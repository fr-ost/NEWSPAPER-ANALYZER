import 'dart:convert';
import 'dart:io';

import 'package:bcs_daily_news/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final seed = jsonDecode(File('assets/seed/editions.json').readAsStringSync()) as Map;
  final raw = [for (final t in seed['editions'] as List) (jsonDecode(t as String) as Map).cast<String, Object?>()];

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

  test("a story's own source isn't named again as an official website", () {
    final story = Story.parse({
      'id': 'ev_1',
      'headline': 'শিরোনাম',
      'what_happened': 'ঘটনা',
      'sources': [
        {'name': 'UN News', 'url': 'https://news.un.org/feed/view/en/story/2026/12/1'},
      ],
      'official': [
        {'name': 'UN News', 'url': 'https://news.un.org/en/'},
        {'name': 'WHO', 'url': 'https://www.who.int/news'},
      ],
    })!;
    expect([for (final site in story.official) site.uri.host], ['www.who.int']);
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

  test('the quick look for texts that are clean changes nothing', () {
    // What the app does to the others, without that look.
    final unwanted = RegExp('[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u200E\u200F\u202A-\u202E\u2060-\u2069\uFEFF\uFFF9-\uFFFB]');
    final halves = RegExp('[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]');
    String text(String v) => v.replaceAll(unwanted, ' ').trim().replaceAll(halves, '\uFFFD');
    String line(String v, int limit) {
      final t = text(v).replaceAll(RegExp(r'\s+'), ' ');
      return t.length <= limit ? t : '${t.substring(0, limit).replaceAll(halves, '').trimRight()}…';
    }

    Iterable<String> texts(Object? v) => switch (v) {
      final String s => [s],
      final List<Object?> l => l.expand(texts),
      final Map<Object?, Object?> m => m.values.expand(texts),
      _ => const [],
    };
    final all = [
      ...texts(raw),
      ...['', ' ', '\n', 'ক\n\nখ', 'ক  খ', '👍', 'ক👍', '\uD83D', 'ক\uDC4D'],
      // Every letter that could matter: first, last, between two, after a
      // space and twice.
      for (var c = 0; c <= 0xFFFF; c += c < 0x3100 || c >= 0xFE00 ? 1 : 61)
        for (final l in [String.fromCharCode(c)]) ...['$lক', 'ক$l', 'ক$lখ', 'ক $lখ', 'ক$l$lখ'],
    ];
    final wrong = [
      for (final s in all)
        if (cleanLine(s, 300) != line(s, 300) || cleanLine(s, 2) != line(s, 2)) s,
    ];
    expect(wrong, isEmpty);
    final story = Edition.fromJson({
      ...raw.first,
      'stories': [
        {'id': 'a', 'headline': 'b', 'what_happened': 'x', 'gk': all},
      ],
    }).stories.first;
    expect(story.gk, [
      for (final s in all)
        if (text(s).isNotEmpty) text(s),
    ]);
  });

  test('the list keeps three short headlines of an edition', () {
    final all = [for (var i = 0; i < 40; i++) i == 1 ? '  ' : 'শিরোনাম $i ${'ক' * 400}'];
    final e = IndexEntry.parse({'key': '2026-12-22', 'date': '1999-01-01', 'headlines': all})!;
    expect(e.headlines, hasLength(2));
    expect(e.headlines.every((h) => h.length == 301 && h.endsWith('…')), isTrue);
    expect(e.date, DateTime.utc(2026, 12, 22));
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
