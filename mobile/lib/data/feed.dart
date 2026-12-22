/// Reading the feed: which host, how much, and what counts as an answer.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../core/bn.dart';
import '../core/links.dart';
import 'models.dart';

/// Where the feed is published. Any of them may answer with an old copy: raw
/// for five minutes, jsDelivr for half a day, a host whose upload failed for
/// days. FeedSync takes the newest answer, not the first. The last one is the
/// owner's, for the day the others are no more; until then nothing is there.
final defaultBases = [
  Uri.parse('https://raw.githubusercontent.com/fr-ost/newspaper-analyzer/main/feed/v1/'),
  Uri.parse('https://cdn.jsdelivr.net/gh/fr-ost/newspaper-analyzer@main/feed/v1/'),
  Uri.parse('https://bcs.shahriarahmed.net/v1/'),
];

/// Only for trying the app out against another feed (--dart-define=FEED=...).
const _testBase = String.fromEnvironment('FEED');

/// The addresses to ask, in order: those the owner has added, then the ones
/// built in.
List<Uri> feedBases(RemoteInfo info) => _testBase != '' ? [Uri.parse(_testBase)] : {...info.bases, ...defaultBases}.toList();

sealed class FeedAnswer {
  const FeedAnswer();
}

/// The file. [tag] is the server's mark of this version of it, [hash] the
/// engine's (fileHash), the same on every host.
class Fresh extends FeedAnswer {
  const Fresh(this.bytes, this.tag);
  final Uint8List bytes;
  final String? tag;

  String get hash => fileHash(bytes);
  String get text => utf8.decode(bytes);
  Object? get json => jsonDecode(text);
}

/// The version the phone has is still this host's.
class Unchanged extends FeedAnswer {
  const Unchanged();
}

/// This host has no such file (yet).
class Missing extends FeedAnswer {
  const Missing();
}

/// No usable answer from a host.
class FeedTrouble implements Exception {
  const FeedTrouble(this.reason, {this.status, this.retryAfter, this.network = false, this.clock = false});
  final String reason;

  /// Null when the host said nothing.
  final int? status;
  final Duration? retryAfter;

  /// The phone has no connection: not the host's fault.
  final bool network;

  /// The host's certificate didn't pass, as when the phone's date is wrong.
  final bool clock;

  /// Too many requests from this address, which may be shared by a whole
  /// carrier. GitHub says it with 429 or 403.
  bool get busy => status == 429 || status == 403;

  @override
  String toString() => 'feed: $reason';
}

class FeedClient {
  FeedClient({required this.bases, http.Client? client, this.idle = const Duration(seconds: 15), this.total = const Duration(seconds: 60)})
    : _client = client ?? IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 10));

  final http.Client _client;
  final List<Uri> bases;

  /// Without a byte for so long, or not done in so long, a request is given up.
  final Duration idle;
  final Duration total;

  /// Seven times the largest edition so far, and ten years of the list.
  static const editionBytes = 512 * 1024;
  static const indexBytes = 3 * 1024 * 1024;
  static const _maxRedirects = 3;

  /// Usable as a feed's address, by the same rules as app/app_config.py: a
  /// folder of the owner's.
  static bool isBase(Uri u) =>
      u.isScheme('https') &&
      !u.hasPort &&
      u.userInfo.isEmpty &&
      u.path.endsWith('/v1/') &&
      !u.path.contains('//') &&
      !u.path.contains('..') &&
      !u.hasQuery &&
      !u.hasFragment &&
      switch (u.host) {
        'raw.githubusercontent.com' => u.path.startsWith('/fr-ost/'),
        'cdn.jsdelivr.net' => u.path.startsWith('/gh/fr-ost/'),
        final host => isOwnHost(host),
      };

  /// The file at [path] on one host. [tag] must be a mark of that host's.
  Future<FeedAnswer> ask(Uri base, String path, {String? tag, required int maxBytes}) async {
    // Not only given up but stopped, so that it doesn't use the reader's data.
    final stop = Completer<void>();
    void end() => stop.isCompleted ? null : stop.complete();
    final hard = Timer(total, end);
    try {
      var url = base.resolve(path);
      for (var hop = 0; hop <= _maxRedirects; hop++) {
        final request = http.AbortableRequest('GET', url, abortTrigger: stop.future)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json'
          ..headers['User-Agent'] = 'BCSDailyNews-Android';
        if (tag != null) request.headers['If-None-Match'] = tag;
        final r = await _client.send(request).timeout(idle);
        switch (r.statusCode) {
          case 200:
            final out = BytesBuilder(copy: false);
            await for (final chunk in r.stream.timeout(idle)) {
              out.add(chunk);
              if (out.length > maxBytes) throw FeedTrouble('${base.host}: too large', status: 200);
            }
            return Fresh(out.takeBytes(), r.headers['etag']);
          case 304 when tag != null:
            unawaited(r.stream.drain<void>().catchError((_) {}));
            return const Unchanged();
          case 404 || 410:
            unawaited(r.stream.drain<void>().catchError((_) {}));
            return const Missing();
          case 301 || 302 || 303 || 307 || 308:
            unawaited(r.stream.drain<void>().catchError((_) {}));
            url = url.resolve(r.headers['location'] ?? '');
            if (!url.isScheme('https') || url.host.isEmpty) throw FeedTrouble('${base.host} leads elsewhere', status: r.statusCode);
          default:
            final wait = int.tryParse(r.headers['retry-after'] ?? '');
            throw FeedTrouble(
              '${base.host} answered ${r.statusCode}',
              status: r.statusCode,
              retryAfter: wait == null ? null : Duration(seconds: wait),
            );
        }
      }
      throw FeedTrouble('${base.host} leads in a circle', status: 310);
    } on FeedTrouble {
      rethrow;
    } on HandshakeException {
      throw FeedTrouble('${base.host}: certificate', clock: true);
    } on SocketException {
      throw FeedTrouble('${base.host}: no connection', network: true);
    } on Exception catch (e) {
      throw FeedTrouble('${base.host}: ${e.runtimeType}');
    } finally {
      hard.cancel();
      end();
    }
  }

  void close() => _client.close();
}

/// What the owner can tell installed apps without an update: config/app.json in
/// the engine, which comes as "app" in the feed's list. Every part is optional.
class RemoteInfo {
  const RemoteInfo({this.bases = const [], this.shareUrl, this.latestCode = 0, this.latestName, this.minCode = 0, this.updateUrl, this.notice});

  /// Further addresses of the feed, asked first.
  final List<Uri> bases;

  /// What a shared story links to, instead of the Telegram channel.
  final Uri? shareUrl;
  final int latestCode;
  final String? latestName;

  /// Older apps than this can't read the feed well any more.
  final int minCode;
  final Uri? updateUrl;
  final Notice? notice;

  static const none = RemoteInfo();

  static final _nameRx = RegExp(r'^\d{1,4}(\.\d{1,4}){1,3}$');

  /// What can't be read is left out, and so is an address that isn't the
  /// owner's.
  factory RemoteInfo.fromJson(Object? json) {
    if (json is! Map) return none;
    final android = json['android'] is Map ? json['android'] as Map : const {};
    Uri? link(Object? v, bool Function(Uri) allowed) => switch (webUri(v)) {
      final u? when allowed(u) => u,
      _ => null,
    };
    int code(Object? v) => v is int && v > 0 ? v : 0;
    final name = android['latest_name'];
    return RemoteInfo(
      bases: [
        if (json['bases'] is List)
          for (final b in json['bases'] as List) ?link(b, FeedClient.isBase),
      ].take(3).toList(),
      shareUrl: link(json['share_url'], isOwnPage),
      latestCode: code(android['latest_code']),
      latestName: name is String && _nameRx.hasMatch(name) ? name : null,
      minCode: code(android['min_code']),
      updateUrl: link(android['url'], isUpdatePage),
      notice: Notice.parse(json['notice'], (v) => link(v, isOwnPage)),
    );
  }
}

/// A word from the owner, shown at the top of the Today page until it is
/// closed or over.
class Notice {
  const Notice({required this.id, required this.title, required this.body, this.url, this.until});

  final String id;
  final String title;
  final String body;
  final Uri? url;

  /// The last day it is shown.
  final DateTime? until;

  bool overOn(DateTime day) => until?.isBefore(DateTime.utc(day.year, day.month, day.day)) ?? false;

  static Notice? parse(Object? v, Uri? Function(Object?) link) {
    if (v is! Map) return null;
    final id = cleanLine(v['id'], 40), title = cleanLine(v['title'], 80);
    if (id.isEmpty || title.isEmpty) return null;
    return Notice(id: id, title: title, body: cleanLine(v['body'], 400), url: link(v['url']), until: parseDay(v['until']));
  }
}
