import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bcs_daily_news/data/feed.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/data.dart';

const at21 = '2026-12-21T02:00:30Z', at22 = '2026-12-22T02:00:40Z', at22b = '2026-12-22T06:00:00Z';

String edited(String text, void Function(Map<String, Object?> e) change) {
  final e = (jsonDecode(text) as Map).cast<String, Object?>();
  change(e);
  return jsonEncode(e);
}

class _RealNetwork extends HttpOverrides {}

void main() {
  late Store store;
  late FakeHost pages, raw, jsd;
  late DateTime now;
  // 14 editions, as a phone that already has the older ones would see.
  final texts = seedTexts.take(14).toList(), older = texts.skip(1).toList();
  DateTime dhaka(int h, int m, [int s = 0, int day = 22]) => DateTime.utc(2026, 12, day, h - 6, m, s);

  setUp(() async {
    store = await memoryStore();
    pages = FakeHost('pages.example');
    raw = FakeHost('raw.example');
    jsd = FakeHost('jsd.example');
    now = dhaka(8, 12);
  });
  tearDown(() => store.close());

  Future<SyncReport> round({List<FakeHost>? hosts, bool pulled = false, int limit = FeedSync.perRound, String? want}) =>
      FeedSync(store, clientOf(hosts ?? [pages, raw, jsd]), clock: () => now, random: Random(1)).run(pulled: pulled, limit: limit, want: want);
  void asOf(List<FakeHost> hosts, List<String> t, String at, {Object? app}) {
    for (final h in hosts) {
      h.publish(t, at, app: app);
    }
  }

  void forget() {
    for (final h in [pages, raw, jsd]) {
      h.asked.clear();
    }
  }

  test('an empty phone gets every edition, newest first; then one request says nothing is new', () async {
    asOf([pages, raw, jsd], texts, at22);
    final r = await round();
    expect(r.fresh, [for (final e in seedEditions.take(14)) e['key']]);
    expect(pages.asked.take(3), ['editions/2026-12-22.json', 'index.json', 'editions/2026-12-21.json']);
    expect([...raw.asked, ...jsd.asked], isEmpty);
    forget();
    expect((await round()).stored, isFalse);
    expect(pages.asked, ['index.json?tag']);
    expect(raw.asked, isEmpty);
  });

  test('a host that stopped yesterday hides nothing: today by its name, or by the next list', () async {
    asOf([pages, jsd], older, at21);
    raw.publish(texts, at22);
    var r = await round();
    expect(await store.edition('2026-12-22'), isNotNull);
    expect((r.answered, r.busy), (true, false));
    // Also when only the lists tell: an extra edition of the day, on raw only.
    await store.close();
    store = await memoryStore();
    final extra = edited(
      texts.first,
      (e) => e
        ..['key'] = '2026-12-22-m1'
        ..['kind'] = 'extra',
    );
    raw.publish([extra, ...texts], at22);
    r = await round();
    expect(r.fresh, contains('2026-12-22-m1'));
  });

  test('an old copy never replaces a newer one', () async {
    asOf([raw], texts, at22);
    final first = edited(texts.first, (e) => (e['stories']! as List).removeLast());
    jsd.publish([first, ...older], at21);
    await round(hosts: [raw, jsd]);
    for (final trouble in [429, 503]) {
      raw.status = trouble;
      now = now.add(const Duration(hours: 1));
      final r = await round(hosts: [raw, jsd]);
      expect((r.busy, r.stored), (trouble == 429, false));
      expect((await store.edition('2026-12-22'))!.stories.length, (seedEditions.first['stories']! as List).length);
      expect(await store.meta('updatedAt'), at22);
    }
  });

  test('a new list before its file: the next host is asked, an old copy is kept only where there is nothing', () async {
    final fixed = edited(texts.first, (e) => ((e['stories']! as List).first as Map)['what_happened'] = 'সংশোধিত');
    asOf([pages], [fixed, ...older], at22b);
    pages.put('editions/2026-12-22.json', texts.first);
    asOf([raw], [fixed, ...older], at22b);
    await fill(store, without: seedTexts.length - 13);
    // The phone has the morning's version.
    await store.putEdition(Edition.fromJson(jsonDecode(texts.first)), texts.first);
    final r = await round(hosts: [pages, raw]);
    expect(r.changed, ['2026-12-22']);
    expect((await store.edition('2026-12-22'))!.stories.first.whatHappened, 'সংশোধিত');
    // Nowhere yet: the phone's stays, and it isn't asked for again at once.
    raw.put('editions/2026-12-22.json', texts.first);
    final again = edited(fixed, (e) => ((e['stories']! as List).first as Map)['what_happened'] = 'আবার');
    pages.publish([again, ...older], '2026-12-22T07:00:00Z');
    pages.put('editions/2026-12-22.json', fixed);
    expect((await round(hosts: [pages, raw])).stored, isFalse);
    expect((await store.edition('2026-12-22'))!.stories.first.whatHappened, 'সংশোধিত');
    forget();
    await round(hosts: [pages, raw]);
    expect(pages.asked, ['index.json?tag']);
  });

  test('an edition corrected long after its date comes again', () async {
    asOf([raw], texts, at22);
    await round(hosts: [raw]);
    final fixed = [...texts]..[10] = edited(texts[10], (e) => ((e['stories']! as List).first as Map)['headline'] = 'সংশোধিত');
    raw.publish(fixed, at22b);
    forget();
    expect((await round(hosts: [raw])).changed, [seedEditions[10]['key']]);
    expect(raw.asked, ['index.json?tag', 'editions/${seedEditions[10]['key']}.json']);
  });

  test('a page of HTML, a cut file or another\'s file with 200 is that host\'s failure, and changes nothing', () async {
    asOf([raw], texts, at22);
    for (final bad in ['<!doctype html><title>login</title>', '{"schema":1', '[]', '', '{"schema":1,"editions":[]}']) {
      for (final path in ['index.json', 'editions/2026-12-22.json']) {
        pages.files.clear();
        pages.put(path, bad);
        final r = await round(hosts: [pages, raw], limit: 2);
        expect(r.answered, isTrue, reason: bad);
        expect(await store.edition('2026-12-22'), isNotNull, reason: bad);
        expect((await store.editions()).length, 14, reason: bad);
        await store.close();
        store = await memoryStore();
      }
    }
    raw.put('editions/2026-12-22.json', utf8.decode(raw.files['editions/2026-12-21.json']!));
    expect((await round(hosts: [raw])).fresh, isNot(contains('2026-12-22')));
  });

  test('a list that lost editions, or an older one, takes nothing away', () async {
    asOf([raw], texts, at22);
    await round(hosts: [raw]);
    raw.publish(texts.take(2), at22b);
    await round(hosts: [raw]);
    expect((await store.editions()).length, 14);
    expect((await store.editions()).every((e) => e.stored), isTrue);
  });

  group('a feed that was wrong for a while', () {
    Edition? newest(List<Edition> all) => all.firstOrNull;
    Future<Edition?> front() async {
      final library = Library(store, clock: () => now);
      await library.load();
      return newest([?library.latest]);
    }

    /// The edition of [key], made from today's.
    String on(String key) => edited(
      texts.first,
      (e) => e
        ..['key'] = key
        ..['date'] = key.substring(0, 10),
    );

    test('a list from the future shuts out none of the true ones', () async {
      asOf([pages], older, '2099-12-31T23:59:59Z');
      asOf([raw, jsd], older, at21);
      await round();
      expect((await store.stored()).length, older.length);
      asOf([pages, raw, jsd], texts, at22);
      now = now.add(const Duration(hours: 1));
      expect((await round()).fresh, ['2026-12-22']);
      expect(await store.meta('updatedAt'), at22);
    });

    test('an edition of a day that hasn\'t come goes again, one that was read stays', () async {
      for (final at in ['2099-12-31T23:59:59Z', '2026-12-22T02:00:30Z']) {
        await store.close();
        store = await memoryStore();
        now = dhaka(8, 12);
        asOf([raw], [on('2027-12-22'), ...older], at);
        await round(hosts: [raw]);
        expect((await front())!.key, '2027-12-22');
        asOf([raw], texts.take(5).toList(), at22);
        now = now.add(const Duration(hours: 1));
        await round(hosts: [raw]);
        expect((await front())!.key, '2026-12-22');
        expect(await store.editionWith((seedEditions.first['stories']! as List).cast<Map<String, Object?>>().first['id']! as String), '2026-12-22');
        // The list has become shorter, but those can still be read.
        expect((await store.stored()).length, 14, reason: 'listed at $at');
      }
    });

    test('what is no longer listed and was never here goes; one opened by its name stays', () async {
      asOf([raw], texts, at22);
      raw.files.remove('editions/${seedEditions[3]['key']}.json');
      await round(hosts: [raw]);
      final gone = seedEditions[3]['key'];
      expect((await store.editions()).where((e) => !e.stored).map((e) => e.key), [gone]);
      raw.put('editions/2025-01-01.json', on('2025-01-01'));
      await FeedSync(store, clientOf([raw]), clock: () => now).fetch('2025-01-01');
      raw.publish([...texts]..removeAt(3), at22b);
      now = now.add(const Duration(hours: 1));
      await round(hosts: [raw]);
      expect((await store.editions()).map((e) => e.key), isNot(contains(gone)));
      expect((await store.editions()).every((e) => e.stored), isTrue);
      expect(await store.stored(), contains('2025-01-01'));
    });

    test('files that aren\'t there don\'t keep the others back, nor does a clock that ran ahead', () async {
      asOf([raw], texts, at22);
      for (final e in seedEditions.take(3)) {
        raw.files.remove('editions/${e['key']}.json');
      }
      now = DateTime.utc(2030);
      expect((await round(hosts: [raw], limit: 1)).stored, isFalse);
      now = dhaka(8, 12);
      // One at a time: what was asked for in vain comes last.
      final got = <String>[];
      for (var i = 0; i < 14; i++) {
        now = now.add(const Duration(minutes: 6));
        got.addAll((await round(hosts: [raw], limit: 1)).fresh);
      }
      expect(got, [for (final e in seedEditions.take(14).skip(3)) e['key']]);
      asOf([raw], texts, at22);
      now = now.add(const Duration(minutes: 6));
      expect((await round(hosts: [raw])).fresh, [for (final e in seedEditions.take(3)) e['key']]);
    });

    test('an edition has the date its name says, or two would share one place', () async {
      final wrong = [...texts]..[3] = edited(texts[3], (e) => e['date'] = seedEditions.first['date']);
      asOf([raw], wrong, at22);
      expect((await round(hosts: [raw])).fresh.length, 14);
      expect((await store.edition(seedEditions[3]['key']! as String))!.date, DateTime.parse('${seedEditions[3]['date']}T00:00:00Z'));
    });

    test('no row grows beyond what Android can read again', () async {
      Future<bool> read(int headlines, String settings) async {
        final e = {
          'key': '2026-12-22',
          'date': '2026-12-22',
          'headlines': [for (var i = 0; i < headlines; i++) 'ক' * 5999],
        };
        raw.put('index.json', '{"schema":1,"updated_at":"$at22","app":$settings,"editions":[${jsonEncode(e)}]}');
        await store.close();
        store = await memoryStore();
        return (await round(hosts: [raw])).current;
      }

      expect(await read(160, 'null'), isTrue);
      expect((await store.editions()).single.headlines, [for (var i = 0; i < 3; i++) '${'ক' * 300}…']);
      expect(await read(1, '{"share_url":"https://t.me/BCSDailyNews"}'), isTrue);
      expect((await FeedSync.savedInfo(store)).shareUrl, isNotNull);
      const deep = 100000;
      for (final settings in [
        jsonEncode({'x': 'k' * (2200 * 1024)}),
        '{"x":${'[' * deep}${']' * deep}}',
      ]) {
        expect(await read(1, settings), isTrue);
        expect(await store.meta('info'), isNull);
      }
    });
  });

  test('429: a pause that a pull doesn\'t end, within half an hour whatever Retry-After says', () async {
    raw
      ..status = 429
      ..headers = {'retry-after': '138646'};
    asOf([jsd], texts, at22);
    var r = await round(hosts: [raw, jsd], limit: 1);
    expect((r.busy, raw.asked.length), (true, 1));
    // The other host gives today's by its name, and the one of the list.
    expect(r.fresh, ['2026-12-22', '2026-12-21']);
    raw.status = null;
    raw.publish(texts, at22);
    forget();
    r = await round(hosts: [raw, jsd], pulled: true, limit: 1);
    expect(raw.asked, isEmpty);
    expect(r.busy, isFalse);
    // With no host left to ask, that isn't the phone being offline.
    r = await round(hosts: [raw], pulled: true);
    expect((r.unreachable, r.busy, r.current), (false, true, false));
    now = now.add(const Duration(minutes: 37));
    r = await round(hosts: [raw, jsd], limit: 1);
    expect(raw.asked, isNotEmpty);
    expect((r.busy, r.current), (false, true));
  });

  test('the first address refuses: the second one has everything, but may be behind', () async {
    raw.status = 429;
    asOf([jsd], texts, at22);
    await fill(store, without: 7);
    // Before eight, so that today's isn't asked for by its name.
    now = dhaka(7, 30, 0, 23);
    var r = await round(hosts: [raw, jsd]);
    expect(r.fresh, [for (final e in seedEditions.take(7)) e['key']]);
    expect((r.current, r.sure), (true, false));
    raw.status = null;
    asOf([raw], texts, at22);
    now = now.add(const Duration(minutes: 40));
    r = await round(hosts: [raw, jsd]);
    expect((r.current, r.sure), (true, true));
    // And from the mark it left.
    now = now.add(const Duration(minutes: 1));
    r = await round(hosts: [raw, jsd]);
    expect((raw.asked.last, r.current, r.sure), ('index.json?tag', true, true));
  });

  test('an address the owner added is down: GitHub knows as well what is out', () async {
    final own = FakeHost('bcs.shahriarahmed.net')..down = true, github = FakeHost(defaultBases.first.host);
    asOf([github, jsd], texts, at22);
    await fill(store, without: 1);
    now = dhaka(9, 0, 0, 23);
    final r = await round(hosts: [own, github, jsd]);
    expect((own.tries > 0, r.current, r.sure), (true, true, true));
  });

  test('a clock that ran ahead leaves no host alone for good', () async {
    await fill(store, without: 1);
    now = DateTime.utc(2030, 1, 5, 3);
    raw.status = 429;
    jsd.status = 500;
    await round(hosts: [raw, jsd]);
    raw.status = jsd.status = null;
    asOf([raw, jsd], texts, at22);
    forget();
    now = dhaka(9, 0);
    expect((await round(hosts: [raw, jsd])).fresh, ['2026-12-22']);
    expect(raw.asked, isNotEmpty);
    // Both have been open again since.
    raw.status = 500;
    forget();
    now = now.add(const Duration(minutes: 20));
    await round(hosts: [raw, jsd]);
    expect(jsd.asked, isNotEmpty);
  });

  test('a host in trouble is asked once a round, and again by a pull', () async {
    asOf([raw], texts, at22);
    pages.status = 503;
    await round(hosts: [pages, raw]);
    expect(pages.asked.length, 1);
    forget();
    await round(hosts: [pages, raw]);
    expect(pages.asked, isEmpty);
    await round(hosts: [pages, raw], pulled: true);
    expect(pages.asked.length, 1);
  });

  test('offline is no host\'s fault; a 404 is an answer', () async {
    for (final h in [pages, raw, jsd]) {
      h.down = true;
    }
    var r = await round();
    expect((r.unreachable, await store.meta('syncedAt')), (true, null));
    for (final h in [pages, raw, jsd]) {
      h.down = false;
    }
    r = await round();
    expect((r.unreachable, r.stored), (false, false));
    expect(await store.meta('syncedAt'), isNull);
    asOf([pages], texts, at22);
    expect((await round(pulled: true)).fresh.length, 14);
  });

  test('a host that says nothing is let be where another one answers, and comes last', () async {
    asOf([raw, jsd], texts, at22);
    await fill(store);
    raw.down = true;
    // Six openings within an hour. A host that hangs costs ten seconds.
    now = dhaka(9, 0);
    for (var i = 0; i < 6; i++) {
      final r = await round(hosts: [raw, jsd]);
      expect((r.answered, r.current, r.sure), (true, true, false));
      now = now.add(const Duration(minutes: 11));
    }
    expect(raw.tries, 1);
    expect(jsd.tries, 6);
    // For some hours the other is enough, as it has everything. The next
    // morning that one is behind, the first is asked too, and answers again.
    raw.down = false;
    now = dhaka(8, 3, 0, 23);
    final next = edited(
      texts.first,
      (e) => e
        ..['key'] = '2026-12-23'
        ..['date'] = '2026-12-23',
    );
    raw.publish([next, ...texts], '2026-12-23T02:01:00Z');
    forget();
    expect((await round(hosts: [raw, jsd])).fresh, ['2026-12-23']);
    expect([jsd.asked.first, raw.asked.first], ['editions/2026-12-23.json', 'editions/2026-12-23.json']);
    forget();
    now = dhaka(9, 0, 0, 23);
    expect((await round(hosts: [raw, jsd])).sure, isTrue);
    expect(jsd.asked, isEmpty);
  });

  test('a host that once said nothing is given another chance after some hours, at the end of a round', () async {
    asOf([raw, jsd], texts, at22);
    raw.down = true;
    now = dhaka(8, 5);
    await round(hosts: [raw, jsd]);
    // It has a correction at once. The other one keeps its copy for half a day.
    final corrected = [edited(texts.first, (e) => e['rev'] = 9), ...older];
    raw
      ..down = false
      ..publish(corrected, at22b);
    now = dhaka(13, 0);
    expect((await round(hosts: [raw, jsd])).stored, isFalse);
    now = dhaka(14, 30);
    // Not when the reader is waiting.
    expect((await round(hosts: [raw, jsd], pulled: true)).stored, isFalse);
    expect(raw.asked, isEmpty);
    expect((await round(hosts: [raw, jsd])).stored, isFalse);
    expect(raw.asked, ['index.json']);
    now = dhaka(14, 45);
    expect((await round(hosts: [raw, jsd])).changed, ['2026-12-22']);

    // One that goes on saying nothing costs a few seconds every six hours.
    jsd.publish(corrected, at22b);
    raw
      ..down = true
      ..tries = 0;
    for (now = dhaka(15, 0); now.isBefore(dhaka(23, 0)); now = now.add(const Duration(minutes: 20))) {
      await round(hosts: [raw, jsd]);
    }
    expect(raw.tries, 2);
  });

  test('a bad connection is held against no host: the next round asks all as before', () async {
    asOf([pages, raw, jsd], texts, at22);
    for (final trouble in [TimeoutException('no byte for a while'), const HandshakeException('CERTIFICATE_VERIFY_FAILED: Hostname mismatch')]) {
      final weak = FeedClient(bases: [pages.base, raw.base, jsd.base], client: MockClient((_) async => throw trouble));
      for (var i = 0; i < 4; i++) {
        expect((await FeedSync(store, weak, clock: () => now).run()).unreachable, isTrue);
        now = now.add(const Duration(minutes: 6));
      }
      expect((await round()).sure, isTrue, reason: '$trouble');
      expect([...raw.asked, ...jsd.asked], isEmpty);
    }
  });

  test('several editions come over few connections, and are given up when two don\'t', () async {
    asOf([raw], texts, at22);
    var now2 = 0, most = 0, clients = 0;
    FeedClient client() {
      clients++;
      return FeedClient(
        bases: [raw.base],
        client: MockClient((r) async {
          most = max(most, ++now2);
          await Future<void>.delayed(const Duration(milliseconds: 5));
          now2--;
          return raw.answer(r);
        }),
      );
    }

    final library = Library(store, clock: () => now);
    await library.load();
    final sync = Sync(store, library, client: (_) => client(), clock: () => now);
    addTearDown(sync.dispose);
    final keys = [for (final e in seedEditions.take(14)) e['key']! as String];
    await sync.fetchAll(keys.take(6).toList());
    expect((clients, most), (1, 2));
    expect([for (final e in library.editions) e.key], keys.take(6));
    // Who has left the page wants no more of them.
    var wanted = true;
    final report = await FeedSync(store, client(), clock: () => now).fetchAll(keys.skip(6).toList(), wanted: () => wanted, onStored: () => wanted = false);
    expect(report.fresh.length, inInclusiveRange(1, 2));
    for (final key in keys.skip(8)) {
      raw.files.remove('editions/$key.json');
    }
    forget();
    await sync.fetchAll(keys.skip(8).toList());
    expect(raw.asked.length, lessThanOrEqualTo(3));
    expect(sync.fetched!.answered, isTrue);
  });

  test('what can\'t be kept is an exception, also halfway', () async {
    // The phone is full from the second edition on.
    final client = MockClient((r) async {
      if (r.url.path.endsWith('2026-12-21.json')) await store.close();
      return raw.answer(r);
    });
    final filling = FeedClient(bases: [raw.base], client: client);
    raw.publish(texts, at22);
    await expectLater(FeedSync(store, filling, clock: () => now).run(), throwsException);
    expect(raw.asked, contains('editions/2026-12-22.json'));
  });

  test('a newer schema asks for an update and keeps the rest', () async {
    asOf([raw], texts, at22);
    raw.put('editions/2026-12-22.json', edited(texts.first, (e) => e['schema'] = 9));
    final r = await round(hosts: [raw]);
    expect((r.needsUpdate, r.fresh.contains('2026-12-22')), (true, false));
    raw.put('index.json', '{"schema":9}');
    expect((await round(hosts: [raw])).needsUpdate, isTrue);
  });

  test('when today is asked for', () async {
    asOf([raw], older, at21);
    await fill(store, without: seedTexts.length - 13);
    Future<List<String>> at(DateTime t) async {
      now = t;
      forget();
      await round(hosts: [raw]);
      return raw.asked;
    }

    expect(await at(dhaka(7, 59)), isNot(contains('editions/2026-12-22.json')));
    expect(await at(dhaka(8, 2, 10)), isNot(contains('editions/2026-12-22.json')));
    expect(await at(dhaka(8, 2, 15)), contains('editions/2026-12-22.json'));
    expect(await at(dhaka(8, 3)), isNot(contains('editions/2026-12-22.json')));
    expect(await at(dhaka(8, 3, 20)), contains('editions/2026-12-22.json'));
    expect(await at(dhaka(22, 5)), isNot(contains('editions/2026-12-22.json')));
    // The list may still be yesterday's at 8:05; the name is enough.
    raw.put('editions/2026-12-22.json', texts.first);
    expect(await at(dhaka(8, 5)), contains('editions/2026-12-22.json'));
    expect((await store.editions()).first.key, '2026-12-22');
    // A notification names it at 8:00:50.
    await store.close();
    store = await memoryStore();
    now = dhaka(8, 0, 50);
    expect((await round(hosts: [raw], want: '2026-12-22', limit: 0)).fresh, ['2026-12-22']);
  });

  test('the open app looks at 8:02:15, each minute till 8:10, each ten till 22:00', () {
    Duration? next(int h, int m, [int s = 0, String latest = '2026-12-21']) => FeedSync.nextLook(dhaka(h, m, s), latest: latest);
    expect(next(7, 59), const Duration(minutes: 3, seconds: 15));
    expect(
      (next(8, 2, 15), next(8, 9, 59), next(8, 10), next(21, 59), next(22, 0)),
      (const Duration(minutes: 1), const Duration(minutes: 1), const Duration(minutes: 10), const Duration(minutes: 10), null),
    );
    expect(next(8, 2, 0, '2026-12-22'), isNull);
    // Abroad or with another time zone set, the moment is the same.
    expect(FeedSync.nextLook(DateTime.parse('2026-12-22T03:00:00+01:00'), latest: '2026-12-21'), const Duration(seconds: 135));
  });

  test('a long archive comes in steps of 30, newest first, an older one when it is opened', () async {
    raw.publish(archiveOf(62), at22);
    final first = (await round(hosts: [raw])).fresh;
    // Today's by its name, and 30 more from the list.
    expect(first, [for (final e in (await store.editions()).take(31)) e.key]);
    final old = await FeedSync(store, clientOf([raw]), clock: () => now).fetch('2026-10-24');
    expect(old.$1!.key, '2026-10-24');
    expect((await round(hosts: [raw])).fresh.length, 30);
    forget();
    expect((await round(hosts: [raw])).stored, isFalse);
    expect(raw.asked, ['index.json?tag']);
    expect((await store.editions()).every((e) => e.stored), isTrue);
  });

  test('the bundled editions are the feed\'s own files: nothing is fetched twice', () async {
    raw.publish(seedTexts, at22);
    await fill(store);
    await round(hosts: [raw]);
    expect(raw.asked, ['index.json']);
  });

  test('the owner\'s word comes with the newest list', () async {
    asOf(
      [pages],
      older,
      at21,
      app: {
        'schema': 1,
        'bases': ['https://old.shahriarahmed.net/v1/'],
      },
    );
    raw.publish(
      texts,
      at22,
      app: {
        'schema': 1,
        'bases': ['https://evil.example/v1/', 'https://new.shahriarahmed.net/v1/'],
        'android': {'latest_code': 3, 'latest_name': '1.2.0', 'url': 'https://github.com/fr-ost/newspaper-analyzer/releases/latest'},
        'share_url': 'https://play.google.com/store/apps/details?id=com.evil.app',
        'notice': {'id': 'n1', 'title': '  শুভ\nনববর্ষ ', 'body': 'আজ ছুটি।', 'url': 'https://t.me/someone_else', 'until': '2026-12-24'},
      },
    );
    await round();
    final info = await FeedSync.savedInfo(store);
    expect(info.bases, [Uri.parse('https://new.shahriarahmed.net/v1/')]);
    expect((info.latestCode, info.latestName, info.updateUrl?.host, info.shareUrl), (3, '1.2.0', 'github.com', null));
    expect((info.notice!.title, info.notice!.url), ('শুভ নববর্ষ', null));
    expect((info.notice!.overOn(DateTime(2026, 12, 24, 23)), info.notice!.overOn(DateTime(2026, 12, 25))), (false, true));
    raw.publish(texts, at22b);
    now = now.add(const Duration(hours: 1));
    await round(hosts: [raw]);
    expect((await FeedSync.savedInfo(store)).bases, isEmpty);
    for (final bad in [
      'http://bcs.shahriarahmed.net/v1/',
      'https://bcs.shahriarahmed.net/',
      'https://bcs.shahriarahmed.net:8443/v1/',
      'https://u@bcs.shahriarahmed.net/v1/',
      'https://bcs.shahriarahmed.net/v1/?q=/v1/',
      'https://bcs.shahriarahmed.net/a//v1/',
      'https://shahriarahmed.net.evil.example/v1/',
      'https://evilshahriarahmed.net/v1/',
      'https://raw.githubusercontent.com/someone/newspaper-analyzer/main/feed/v1/',
      'https://cdn.jsdelivr.net/gh/someone/x@main/feed/v1/',
      'https://bcs-daily-feed.pages.dev/v1/',
    ]) {
      expect(FeedClient.isBase(Uri.parse(bad)), isFalse, reason: bad);
    }
    expect(defaultBases.every(FeedClient.isBase), isTrue);
  });

  test('a feed without updated_at and hashes is read as before', () async {
    raw.publish(texts, at22);
    final j = jsonDecode(utf8.decode(raw.files['index.json']!)) as Map<String, Object?>..remove('updated_at');
    for (final e in j['editions']! as List) {
      (e as Map).remove('hash');
    }
    raw.put('index.json', jsonEncode(j));
    expect((await round(hosts: [raw])).fresh.length, 14);
    expect((await store.editions()).every((e) => e.stored), isTrue);
    // It doesn't say what has changed: the last three days are asked for
    // again, and only what is new is stored.
    forget();
    now = now.add(const Duration(minutes: 11));
    raw.put('editions/2026-12-21.json', edited(texts[1], (e) => (e['stories']! as List).removeLast()));
    expect((await round(hosts: [raw])).changed, ['2026-12-21']);
    expect(raw.asked, [
      'index.json?tag',
      for (final d in [22, 21, 20, 19]) 'editions/2026-12-$d.json',
    ]);
    forget();
    await round(hosts: [raw]);
    expect(raw.asked, ['index.json?tag']);
    // And no other host is asked for a list that names the day's edition.
    asOf([jsd], older, at21);
    now = now.add(const Duration(minutes: 20));
    await round(hosts: [raw, jsd]);
    expect(jsd.asked, isEmpty);
  });

  test('without hashes a corrected edition stays until one comes that was corrected later', () async {
    List<String> as(int? rev, String headline) => [
      for (final t in texts)
        edited(t, (e) {
          ((e['stories']! as List).first as Map)['headline'] = headline;
          rev == null ? e.remove('rev') : e['rev'] = rev;
        }),
    ];
    void serve(List<String> editions, String at) {
      raw.publish(editions, at);
      final j = jsonDecode(utf8.decode(raw.files['index.json']!)) as Map<String, Object?>;
      for (final e in j['editions']! as List) {
        (e as Map).remove('hash');
      }
      raw.put('index.json', jsonEncode(j));
    }

    Future<Set<String>> firsts() async => {
      for (final key in ['2026-12-22', '2026-12-21', '2026-12-20']) (await store.edition(key))!.stories.first.headline,
    };
    await fill(store);
    final corrected = await firsts();
    serve(as(null, 'যেমন ছিল'), at22);
    var r = await round(hosts: [raw]);
    expect(raw.asked, contains('editions/2026-12-21.json'));
    expect(r.stored, isFalse);
    expect(await firsts(), corrected);
    serve(as(3, 'আবার ঠিক করা'), at22b);
    now = now.add(const Duration(hours: 5));
    r = await round(hosts: [raw]);
    expect(r.changed, containsAll(<String>['2026-12-22', '2026-12-21', '2026-12-20']));
    expect(await firsts(), {'আবার ঠিক করা'});
  });

  test('a corrected answer key keeps the reader\'s answer and marks it again', () async {
    final text = texts.first;
    final e = Edition.fromJson(jsonDecode(text)), q = e.mcqs.first;
    await store.putEdition(e, text);
    final library = Library(store, clock: () => now);
    await library.load();
    final right = (q.answer + 1) % q.options.length;
    await library.answer(Quiz.daily(e)!, q, right);
    expect((await store.subjectScores()).single, (subject: q.subject.id, right: 0, wrong: 1));
    final fixed = edited(text, (j) => ((j['mcqs']! as List).first as Map)['answer'] = right);
    final e2 = Edition.fromJson(jsonDecode(fixed));
    expect(e2.mcqs.first.id, q.id);
    await store.putEdition(e2, fixed);
    expect((await store.subjectScores()).single, (subject: q.subject.id, right: 1, wrong: 0));
    expect(library.answers(Quiz.daily(e2)!.id)[e2.mcqs.first.id], right);
  });

  test('search: newest first, and by the order in the edition', () async {
    await fill(store);
    final all = await store.search([], limit: 500);
    expect(
      [for (final h in all) h.story],
      [
        for (final e in await store.editions())
          for (final s in (await store.edition(e.key))!.stories) s.id,
      ],
    );
  });

  group('for the screens', () {
    test('coming to the front reads the feed when it is time', () async {
      asOf([raw], older, at21);
      await fill(store, without: seedTexts.length - 13);
      now = dhaka(8, 5);
      final library = Library(store, clock: () => now);
      await library.load();
      final sync = Sync(store, library, client: (_) => clientOf([raw]), clock: () => now);
      await sync.resume();
      expect((library.latest!.key, sync.report!.unreachable, sync.report!.current), ('2026-12-21', false, true));
      forget();
      now = dhaka(8, 7);
      await sync.resume();
      expect(raw.asked, isEmpty);
      raw.publish(texts, at22);
      now = dhaka(8, 10, 1);
      final a = sync.run(), b = sync.run();
      expect(sync.running, isTrue);
      expect(identical(await a, await b), isTrue);
      expect((library.latest!.key, sync.last!.toUtc()), ('2026-12-22', now));
      forget();
      now = dhaka(8, 19);
      await sync.resume();
      expect(raw.asked, isEmpty);
      now = dhaka(8, 21);
      await sync.resume();
      expect(raw.asked, ['index.json?tag']);
      raw.down = true;
      await sync.run();
      expect(sync.report!.unreachable, isTrue);
      expect(sync.last!.toUtc(), dhaka(8, 21));
    });

    test('a list shows at once, also when none of its editions could be fetched', () async {
      asOf([raw], older, at21);
      await fill(store, without: seedTexts.length - 13);
      await store.setMeta('listedOn', '2026-12-20');
      now = dhaka(7, 30);
      final library = Library(store, clock: () => now);
      await library.load();
      final sync = Sync(store, library, client: (_) => clientOf([raw]), clock: () => now);
      await sync.run();
      expect(library.info('2026-12-22'), isNull);
      var revision = library.revision;
      await sync.run();
      expect(library.revision, revision, reason: 'the same list on the same day');

      asOf([raw], texts, at22);
      raw.failing['editions/2026-12-22.json'] = 500;
      await sync.run();
      expect((sync.report!.stored, sync.report!.listed), (false, true));
      expect(library.info('2026-12-22')?.stored, isFalse);

      raw.failing.clear();
      now = dhaka(7, 40);
      await sync.run();
      expect(library.latest!.key, '2026-12-22');
      // Read on another day, it says something new of the days before.
      revision = library.revision;
      now = dhaka(7, 30).add(const Duration(days: 2));
      expect(library.withoutEdition, isNot(contains('2026-12-23')));
      await sync.run();
      expect(library.withoutEdition, contains('2026-12-23'));
      expect(library.revision, revision, reason: 'no edition has changed');
    });

    group('the internet that was missing', () {
      late Library library;
      late Sync sync;
      setUp(() async {
        asOf([raw], texts, at22);
        await fill(store, without: seedTexts.length - 13);
        now = dhaka(8, 40);
        raw.down = true;
        library = Library(store, clock: () => now);
        await library.load();
        sync = Sync(store, library, client: (_) => clientOf([raw]), clock: () => now);
        await sync.resume();
        expect((sync.report!.unreachable, library.latest!.key), (true, '2026-12-21'));
      });
      tearDown(() => sync.dispose());

      test('is used as soon as the reader is back from switching it on', () async {
        raw.down = false;
        now = dhaka(8, 40, 20);
        await sync.resume();
        expect(library.latest!.key, '2026-12-22');
        forget();
        await sync.resume();
        expect(raw.asked, isEmpty, reason: 'nothing is missing now');
      });

      test('is used by the open app as soon as the phone has it', () async {
        raw.down = false;
        sync.online();
        expect((sync.running, sync.report), (true, null), reason: 'the page no longer says that there is none');
        await sync.run();
        expect(library.latest!.key, '2026-12-22');
        // The phone tells of every connection. That alone is no reason to ask.
        forget();
        sync.online();
        expect(sync.running, isFalse);
      });

      test('is used after the round that was still looking for it', () async {
        final round = sync.run();
        sync.online();
        expect((await round).unreachable, isTrue);
        raw.down = false;
        expect(sync.running, isTrue);
        await sync.run();
        expect(library.latest!.key, '2026-12-22');
      });

      test('is no reason to look while the app is put away', () async {
        sync.pause();
        raw.down = false;
        sync.online();
        expect(sync.running, isFalse);
      });
    });

    test('the pages hear only of what is new, also when the check in the background brought it', () async {
      await fill(store, without: 1);
      final library = Library(store, clock: () => now);
      await library.load();
      var told = 0;
      library.addListener(() => told++);
      final open = library.latest!, older = (await library.edition('2026-12-20'))!;
      await library.wake();
      expect(told, 0);
      // Another day has begun.
      now = dhaka(0, 1, 0, 23);
      await library.wake();
      expect(told, 1);
      await library.wake();
      expect(told, 1);
      // Another part of the app has stored one.
      await store.putEdition(Edition.fromJson(jsonDecode(texts.first)), texts.first);
      final revision = library.revision;
      await library.wake();
      expect((told, library.latest!.key), (2, '2026-12-22'));
      expect(library.revision, greaterThan(revision));
      expect(identical(library.peek('2026-12-21'), open), isTrue, reason: 'nobody reading in it is disturbed');
      final fixed = edited(texts[2], (e) => ((e['stories']! as List).first as Map)['headline'] = 'সংশোধিত');
      await store.putEdition(Edition.fromJson(jsonDecode(fixed)), fixed);
      await library.wake();
      expect((library.peek('2026-12-20')!.stories.first.headline, identical(library.peek('2026-12-21'), open)), ('সংশোধিত', true));
      expect(older.stories.first.headline, isNot('সংশোধিত'));
      // Those who ask at the same time get the same one.
      final both = await Future.wait([library.edition('2026-12-19'), library.edition('2026-12-19')]);
      expect(identical(both.first, both.last), isTrue);
    });

    test('an open app gets the day\'s edition by itself, one in the background asks nothing', () async {
      asOf([raw], older, at21);
      await fill(store, without: seedTexts.length - 13);
      final library = Library(store, clock: () => dhaka(8, 2, 12));
      await library.load();
      // Each time the clock starts three seconds before the look: a busy machine needs a while.
      Sync opened() {
        final start = DateTime.now();
        return Sync(store, library, client: (_) => clientOf([raw]), clock: () => dhaka(8, 2, 12).add(DateTime.now().difference(start)));
      }

      final sync = opened();
      await sync.resume();
      expect(library.latest!.key, '2026-12-21');
      sync.pause();
      forget();
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(raw.asked, isEmpty);
      sync.dispose();

      // The same seconds again, and this time the app stays open.
      final open = opened();
      await open.resume();
      raw.publish(texts, at22);
      forget();
      for (var i = 0; i < 200 && library.latest!.key != '2026-12-22'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(raw.asked.first, 'editions/2026-12-22.json');
      expect(library.latest!.key, '2026-12-22');
      open.dispose();
    });

    test('a phone without room is known as such, until there is some', () async {
      final folder = await Directory.systemTemp.createTemp('full');
      addTearDown(() => folder.delete(recursive: true));
      final phone = await Store.open(factory: databaseFactoryFfiNoIsolate, folder: folder.path, shared: false);
      addTearDown(phone.close);
      Future<void> file(String sql) async {
        final db = await databaseFactoryFfiNoIsolate.openDatabase('${folder.path}/${Store.contentFile}', options: OpenDatabaseOptions(singleInstance: false));
        await db.execute(sql);
        await db.close();
      }

      asOf([raw], older, at21);
      final library = Library(phone, clock: () => now);
      await library.load();
      final sync = Sync(phone, library, client: (_) => clientOf([raw]), clock: () => now);
      addTearDown(sync.dispose);
      // The list still fits, the editions don't: once when the day's is asked
      // for by its name, once when they come one after the other.
      await file("CREATE TRIGGER full BEFORE UPDATE OF body ON editions BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END");
      for (final time in [dhaka(8, 5, 0, 21), dhaka(7, 0)]) {
        now = time;
        await expectLater(sync.run(), throwsA(isA<DatabaseException>()), reason: '$time');
        expect((sync.full, sync.running, sync.report), (true, false, null), reason: '$time');
      }
      // Nor can one that the reader opens be kept.
      final other = Sync(phone, library, client: (_) => clientOf([raw]), clock: () => now);
      addTearDown(other.dispose);
      expect(await other.fetch('2026-12-21'), isNull);
      expect(other.full, isTrue);
      // A round nobody asked for leaves it at that.
      now = dhaka(9, 0);
      await sync.resume();
      expect(sync.full, isTrue);
      // The check in the background is writing: that isn't a full phone.
      await file('DROP TRIGGER full');
      await file("CREATE TRIGGER busy BEFORE UPDATE OF body ON editions BEGIN SELECT RAISE(ABORT, 'database is locked'); END");
      await expectLater(sync.run(), throwsA(isA<DatabaseException>()));
      expect(sync.full, isFalse);
      await file('DROP TRIGGER busy');
      expect((await sync.run()).fresh, isNotEmpty);
      expect(sync.full, isFalse);
    });
  });

  group('client', () {
    final a = Uri.parse('https://a.example/v1/');
    FeedClient client(Future<http.StreamedResponse> Function(http.BaseRequest) f, {Duration idle = const Duration(seconds: 2)}) =>
        FeedClient(bases: [a], client: MockClient.streaming((r, _) => f(r)), idle: idle);
    http.StreamedResponse to(String where) => http.StreamedResponse(const Stream.empty(), 301, headers: {'location': where});

    test('follows a redirect to https only, and stops at the size limit', () async {
      final ok = client((r) async => r.url.host == 'n.example' ? http.StreamedResponse(Stream.value(utf8.encode('N')), 200) : to('https://n.example/i'));
      expect(utf8.decode((await ok.ask(a, 'index.json', maxBytes: 10) as Fresh).bytes), 'N');
      expect(client((_) async => to('http://n.example/i')).ask(a, 'i', maxBytes: 10), throwsA(isA<FeedTrouble>()));
      expect(client((_) async => to('https://a.example/i')).ask(a, 'i', maxBytes: 10), throwsA(isA<FeedTrouble>()));
      final big = client((_) async => http.StreamedResponse(Stream.fromIterable([for (var i = 0; i < 40; i++) List.filled(65536, 32)]), 200));
      expect(big.ask(a, 'i', maxBytes: FeedClient.editionBytes), throwsA(isA<FeedTrouble>()));
    });

    test('goes through the phone\'s proxy, and past it when that is gone', () async {
      // Flutter's tests answer every request with 400 unless told otherwise.
      final asked = <String>[];
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      proxy.listen((r) async {
        asked.add('${r.method} ${r.requestedUri}');
        r.response.statusCode = 403;
        await r.response.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        final through = FeedClient(bases: [a], proxy: '127.0.0.1:${proxy.port}');
        await expectLater(through.ask(a, 'index.json', maxBytes: 10), throwsA(isA<FeedTrouble>()));
        expect(asked.single, startsWith('CONNECT'));
        expect(asked.single, contains('a.example:443'));
        through.close();
        // The phone has left that network. This address answers by itself.
        final own = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => own.close(force: true));
        own.listen((r) async {
          r.response.write('here');
          await r.response.close();
        });
        final gone = proxy.port;
        await proxy.close(force: true);
        final direct = FeedClient(bases: [a], proxy: '127.0.0.1:$gone');
        final answer = await direct.ask(Uri.parse('http://127.0.0.1:${own.port}/v1/'), 'index.json', maxBytes: 10);
        expect(utf8.decode((answer as Fresh).bytes), 'here');
        direct.close();
      }, _RealNetwork());
    });

    test('blames the clock only for a certificate that has run out or isn\'t valid yet', () async {
      for (final (said, clock) in [
        ('CERTIFICATE_VERIFY_FAILED: certificate has expired(handshake.cc:297)', true),
        ('CERTIFICATE_VERIFY_FAILED: certificate is not yet valid(handshake.cc:297)', true),
        // A network that wants to be logged in to, and one whose data is used up.
        ('CERTIFICATE_VERIFY_FAILED: Hostname mismatch(handshake.cc:297)', false),
        ('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate(handshake.cc:297)', false),
        ('Connection terminated during handshake', false),
        ('Handshake error in client (OS Error: WRONG_VERSION_NUMBER)', false),
      ]) {
        final cut = client((_) async => throw HandshakeException(said));
        await expectLater(cut.ask(a, 'i', maxBytes: 10), throwsA(isA<FeedTrouble>().having((e) => (e.clock, e.silent), said, (clock, true))));
      }
    });

    test('gives up a body that stops coming', () async {
      final slow = client(
        (_) async => http.StreamedResponse(Stream.fromFutures([Future.value(utf8.encode('{')), Future.delayed(const Duration(seconds: 1), () => utf8.encode('}'))]), 200),
        idle: const Duration(milliseconds: 100),
      );
      await expectLater(slow.ask(a, 'i', maxBytes: 10), throwsA(isA<FeedTrouble>()));
    });
  });
}
