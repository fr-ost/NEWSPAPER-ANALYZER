import 'dart:convert';
import 'dart:io';

import 'package:bcs_daily_news/data/feed.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Fourteen editions, of 9 to 22 December 2026: the text of each file, as the
/// feed serves it. A copy, for the bundled ones are other ones at each release.
final List<String> seedTexts = ((jsonDecode(File('test/support/editions.json').readAsStringSync()) as Map)['editions'] as List).cast<String>();
final List<Map<String, Object?>> seedEditions = [for (final t in seedTexts) (jsonDecode(t) as Map).cast<String, Object?>()];

/// These editions and older ones made from them, [count] in all, newest first.
List<String> archiveOf(int count) => [
  for (var i = 0; i < count; i++)
    if (i < seedTexts.length)
      seedTexts[i]
    else
      () {
        final e = {...seedEditions[i % seedEditions.length]};
        final day = DateTime.parse('${seedEditions.first['date']}T00:00:00Z').subtract(Duration(days: i)).toIso8601String().substring(0, 10);
        return jsonEncode({
          ...e,
          'key': day,
          'date': day,
          'weekly': null,
          'stories': [
            for (final s in e['stories']! as List) {...(s as Map).cast<String, Object?>(), 'id': '${s['id']}_$i'},
          ],
        });
      }(),
];

/// A database in memory. Each call makes a new one.
Future<Store> memoryStore() {
  sqfliteFfiInit();
  return Store.open(factory: databaseFactoryFfiNoIsolate, shared: false);
}

/// Puts these editions in, but for the newest [without].
Future<void> fill(Store store, {int without = 0}) async {
  for (final t in seedTexts.skip(without)) {
    await store.putEdition(Edition.fromJson(jsonDecode(t)), t);
  }
}

/// One of the feed's hosts, in memory.
class FakeHost {
  FakeHost(String host) : base = Uri.parse('https://$host/v1/');

  final Uri base;
  final files = <String, List<int>>{};

  /// The paths asked for, with "?tag" after those that showed one.
  final asked = <String>[];
  final failing = <String, int>{};
  int? status;
  Map<String, String> headers = const {};

  /// It says nothing at all, as when there is no connection to it.
  bool down = false;

  /// How often it was tried, also while it was [down].
  int tries = 0;

  /// Serves [texts], newest first, with a list last changed [at].
  void publish(Iterable<String> texts, String at, {Object? app}) {
    files.clear();
    final entries = <Object>[];
    for (final t in texts) {
      final e = (jsonDecode(t) as Map).cast<String, Object?>(), bytes = utf8.encode(t);
      files['editions/${e['key']}.json'] = bytes;
      entries.add({
        'key': e['key'], 'date': e['date'], 'stories': (e['stories']! as List).length, 'mcqs': (e['mcqs']! as List).length, 'weekly': e['weekly'] != null,
        'headlines': [for (final s in (e['stories']! as List).take(3)) (s as Map)['headline']], 'hash': fileHash(bytes), 'bytes': bytes.length, //
      });
    }
    files['index.json'] = utf8.encode(jsonEncode({'schema': 1, 'updated_at': at, 'latest': seedEditions.first['key'], 'app': ?app, 'editions': entries}));
  }

  void put(String path, String text) => files[path] = utf8.encode(text);

  http.Response answer(http.Request r) {
    tries++;
    if (down) throw const SocketException('down');
    final path = r.url.path.substring(base.path.length), tag = r.headers['If-None-Match'];
    asked.add(tag == null ? path : '$path?tag');
    if ((failing[path] ?? status) case final int s) return http.Response('trouble', s, headers: headers);
    final bytes = files[path];
    if (bytes == null) return http.Response('not found', 404);
    final mine = '"${base.host}-${fileHash(bytes)}"';
    if (tag == mine) return http.Response('', 304);
    return http.Response.bytes(bytes, 200, headers: {'etag': mine, 'content-type': 'application/json'});
  }
}

FeedClient clientOf(List<FakeHost> hosts) => FeedClient(bases: [for (final h in hosts) h.base], client: MockClient((r) async => hosts.firstWhere((h) => h.base.host == r.url.host).answer(r)));
