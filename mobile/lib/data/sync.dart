import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/bn.dart';
import 'feed.dart';
import 'library.dart';
import 'models.dart';
import 'store.dart';

/// What one round of reading the feed brought.
class SyncReport {
  const SyncReport({
    this.fresh = const [],
    this.changed = const [],
    this.answered = false,
    this.current = false,
    this.listed = false,
    this.busy = false,
    this.needsUpdate = false,
    this.clockWrong = false,
  });

  /// Editions that are new on the phone, newest first.
  final List<String> fresh;

  /// Editions that came again with other contents.
  final List<String> changed;

  /// A host answered, if only that it has no such file; or none was asked
  /// because all of them are to be left alone for a while, which is said only
  /// of hosts that did answer.
  final bool answered;

  /// A host gave the list as it is now: what it doesn't name isn't there yet.
  final bool current;

  /// The phone's list of editions is another one than before, or was read on
  /// another day.
  final bool listed;

  /// A host refused because too many ask from this address.
  final bool busy;

  /// The feed has something only a newer version of the app can read.
  final bool needsUpdate;

  /// No certificate passed: the phone's date is probably wrong.
  final bool clockWrong;

  bool get unreachable => !answered;
  bool get stored => fresh.isNotEmpty || changed.isNotEmpty;
}

class _Round {
  _Round(({List<Uri> open, bool busy}) hosts, {this.onStored}) : open = hosts.open, answered = hosts.open.isEmpty, busy = hosts.open.isEmpty && hosts.busy;

  /// The hosts to ask, in order. One that fails is not asked again.
  final List<Uri> open;
  final void Function()? onStored;
  final fresh = <String>[], changed = <String>[];
  bool answered, busy;
  bool current = false, listed = false, needsUpdate = false, clockWrong = false;

  SyncReport get report => SyncReport(
    fresh: fresh..sort((a, b) => compareEditions(b, a)),
    changed: changed..sort((a, b) => compareEditions(b, a)),
    answered: answered,
    current: current,
    listed: listed,
    busy: busy,
    needsUpdate: needsUpdate,
    clockWrong: clockWrong && !answered,
  );
}

/// One round: today's edition by its name, the list, then the editions that
/// are missing or have changed, newest first. Also used by the background
/// check.
///
/// The rule that matters is that the newest answer counts, not the first: a
/// host that is behind answers 200 like any other. The list's updated_at says
/// how new it is, and an edition's hash in it whether a file is the right one.
/// Nothing is ever taken off the phone.
class FeedSync {
  FeedSync(this.store, this.client, {DateTime Function()? clock, Random? random}) : _clock = clock ?? DateTime.now, _random = random ?? Random();

  final Store store;
  final FeedClient client;
  final DateTime Function() _clock;
  final Random _random;

  /// So many files at most in one round: about 270 KB. The newest come first;
  /// after a year without the app the rest come over the next rounds, or when
  /// one is opened (fetch).
  static const perRound = 30;

  /// After 8:00 in Bangladesh: when to begin to ask for the day's edition,
  /// when the list should name it, and when to stop. Most reach the feed
  /// between 8:00:15 and 8:02:10, and hosts keep a "not found" for five
  /// minutes: who asks too early waits longer, and with them all who get their
  /// answers from the same place.
  static const _firstLook = Duration(seconds: 135), _due = Duration(minutes: 10), _lastLook = Duration(hours: 14);

  /// The engine may write an edition again for two days after its date.
  static const _rewritten = Duration(days: 3);

  static Duration _sinceEight(DateTime dhaka) => dhaka.difference(DateTime.utc(dhaka.year, dhaka.month, dhaka.day, 8));

  /// While the app is open: how long until it should look again for the day's
  /// edition. Null for not at all: the app coming to the front and a pull
  /// still do.
  static Duration? nextLook(DateTime now, {required String? latest}) {
    final dhaka = toDhaka(now), since = _sinceEight(dhaka);
    if (latest == isoDay(dhaka)) return null;
    if (since < _firstLook) return _firstLook - since;
    if (since < _due) return const Duration(minutes: 1);
    return since < _lastLook ? const Duration(minutes: 10) : null;
  }

  /// [want] is the edition a notification named. [pulled] when the reader
  /// asked: then hosts are asked again that didn't answer a moment ago, but
  /// not those that said there were too many requests.
  Future<SyncReport> run({String? want, bool pulled = false, int limit = perRound, void Function()? onStored}) async {
    final round = _Round(await _hosts(pulled), onStored: onStored);
    final now = _clock().toUtc(), dhaka = toDhaka(now), today = isoDay(dhaka), since = _sinceEight(dhaka);
    final here = await store.stored();

    // A name that is new can't have an old copy in any cache; the list can.
    final first = want != null && !here.contains(want) ? want : (since >= _firstLook && since < _lastLook && !here.contains(today) ? today : null);
    if (first != null && (pulled || await _passed('lookedAt', const Duration(minutes: 1), now))) {
      await store.setMeta('lookedAt', now.toIso8601String());
      await _edition(round, first, null);
    }

    await _list(round, today: today, due: since >= _due ? today : isoDay(dhaka.subtract(const Duration(days: 1))), now: now);

    if (round.current && !round.needsUpdate) {
      final wanted = await store.wanted(limit, before: pulled ? now : now.subtract(const Duration(minutes: 5)), rewritten: dhaka.subtract(_rewritten));
      var failures = 0, next = 0;
      Future<void> worker() async {
        while (next < wanted.length && failures < 2 && !round.busy) {
          final (:key, :hash) = wanted[next++];
          final got = await _edition(round, key, hash) != null;
          if (!got) failures++;
          // Without a mark in the list, one that is here is asked for again.
          if (!got || hash == null) await store.setTried(key, now);
        }
      }

      // Not [...].wait: what it throws is no Exception, and a full phone is
      // one to the pages.
      await Future.wait([worker(), worker()]);
    }
    return round.report;
  }

  /// Asks for the list until a host has one that is no older than the
  /// phone's and names the [due] edition. If none does, the hosts may all be
  /// behind, or there is no edition: every one is asked, at most every
  /// quarter of an hour.
  Future<void> _list(_Round round, {required String today, required String due, required DateTime now}) async {
    var known = await store.meta('updatedAt') ?? '';
    final all = await _passed('comparedAt', const Duration(minutes: 15), now);
    for (final base in [...round.open]) {
      final mark = _Mark.of(await store.meta('list $base'));
      final answer = await _ask(round, base, 'index.json', tag: mark?.tag, maxBytes: FeedClient.indexBytes);
      String at;
      switch (answer) {
        case null || Missing():
          continue;
        case Unchanged():
          at = mark!.at;
        case Fresh():
          final FeedIndex list;
          try {
            list = FeedIndex.fromJson(answer.json);
          } on NewerSchemaException {
            round.needsUpdate = true;
            return;
          } on FormatException {
            await _down(round, base, const FeedTrouble('no list'));
            continue;
          }
          at = list.updatedAt;
          final notes = {'list $base': answer.tag == null ? null : '$at ${answer.tag}'};
          if (at.compareTo(known) > 0 || known == '') {
            await store.putIndex(list, meta: {...notes, 'updatedAt': known = at, 'info': list.app == null ? null : jsonEncode(list.app)});
            round.listed = true;
          } else {
            await store.setMeta('list $base', notes['list $base']);
          }
      }
      if (at.compareTo(known) < 0) continue;
      if (!round.current) {
        round.current = true;
        if (await store.meta('listedOn') != today) round.listed = true;
        await store.setMeta('syncedAt', now.toIso8601String());
        await store.setMeta('listedOn', today);
      }
      if (!all || await store.listed(due)) return;
      await store.setMeta('comparedAt', now.toIso8601String());
    }
  }

  /// Fetches an edition and stores it; null when no host has it. A file with
  /// another hash than the list's is an old copy: the next host is asked, and
  /// it is kept only where the phone has nothing.
  Future<Edition?> _edition(_Round round, String key, String? hash) async {
    (Edition, Fresh)? older;
    for (final base in [...round.open]) {
      final answer = await _ask(round, base, 'editions/$key.json', maxBytes: FeedClient.editionBytes);
      if (answer is! Fresh) continue;
      final Edition edition;
      try {
        edition = Edition.fromJson(answer.json, expectedKey: key);
      } on NewerSchemaException {
        round.needsUpdate = true;
        return null;
      } on FormatException {
        // With the right hash it is the feed's fault, not the host's.
        if (answer.hash == hash) return null;
        await _down(round, base, const FeedTrouble('no edition'));
        continue;
      }
      if (hash == null || answer.hash == hash) return _put(round, edition, answer);
      older ??= (edition, answer);
    }
    if (older == null || await store.hashOf(key) != null) return null;
    return _put(round, older.$1, older.$2);
  }

  Future<Edition> _put(_Round round, Edition edition, Fresh file) async {
    final mine = await store.hashOf(edition.key);
    if (mine != file.hash) {
      await store.putEdition(edition, file.text, hash: file.hash);
      (mine == null ? round.fresh : round.changed).add(edition.key);
      round.onStored?.call();
    }
    return edition;
  }

  /// One edition the reader opens that isn't on the phone.
  Future<Edition?> fetch(String key) async => _edition(_Round(await _hosts(true)), key, null);

  // ---- The hosts

  /// Those not in a pause, and whether one is because too many asked. After
  /// such a refusal a pull doesn't end the pause.
  Future<({List<Uri> open, bool busy})> _hosts(bool pulled) async {
    final now = _clock().toUtc();
    final open = <Uri>[];
    var busy = false;
    for (final base in client.bases) {
      final p = _Pause.of(await store.meta('pause $base'));
      if (p.until.isBefore(now) || (pulled && !p.busy)) {
        open.add(base);
      } else {
        busy |= p.busy;
      }
    }
    return (open: open, busy: busy);
  }

  Future<FeedAnswer?> _ask(_Round round, Uri base, String path, {String? tag, required int maxBytes}) async {
    if (!round.open.contains(base)) return null;
    try {
      final answer = await client.ask(base, path, tag: tag, maxBytes: maxBytes);
      round.answered = true;
      if (_Pause.of(await store.meta('pause $base')).fails > 0) await store.setMeta('pause $base', null);
      return answer;
    } on FeedTrouble catch (e) {
      if (e.status != null) round.answered = true;
      if (e.busy) round.busy = true;
      if (e.clock) round.clockWrong = true;
      await _down(round, base, e);
      return null;
    }
  }

  /// Not asked again in this round, and by later ones only after 2, 4, 8 …
  /// 30 minutes. What Retry-After says counts within the same limits: jsDelivr
  /// has asked for 38 hours and answered again after a minute. A fifth more or
  /// less, so that phones don't come back all at once.
  Future<void> _down(_Round round, Uri base, FeedTrouble e) async {
    round.open.remove(base);
    if (e.network) return;
    final fails = _Pause.of(await store.meta('pause $base')).fails;
    final seconds = (e.retryAfter?.inSeconds ?? 60 * (2 << min(fails, 4))).clamp(60, 1800) * (0.8 + 0.4 * _random.nextDouble());
    await store.setMeta('pause $base', _Pause(_clock().toUtc().add(Duration(seconds: seconds.round())), fails + 1, busy: e.busy).toString());
  }

  /// The note [key] is older than [time], or from a clock that ran ahead.
  Future<bool> _passed(String key, Duration time, DateTime now) async {
    final at = DateTime.tryParse(await store.meta(key) ?? '');
    return at == null || now.difference(at).abs() >= time;
  }

  static Future<RemoteInfo> savedInfo(Store store) async {
    final text = await store.meta('info');
    if (text == null) return RemoteInfo.none;
    try {
      return RemoteInfo.fromJson(jsonDecode(text));
    } on FormatException {
      return RemoteInfo.none;
    }
  }
}

/// A host's own mark of the list it gave last, and that list's updated_at.
class _Mark {
  const _Mark(this.at, this.tag);
  final String at, tag;

  static _Mark? of(String? note) => switch (note?.indexOf(' ')) {
    null || -1 => null,
    final i => _Mark(note!.substring(0, i), note.substring(i + 1)),
  };
}

class _Pause {
  const _Pause(this.until, this.fails, {required this.busy});
  final DateTime until;
  final int fails;
  final bool busy;

  static final _none = _Pause(DateTime.utc(2000), 0, busy: false);

  static _Pause of(String? note) => switch (note?.split(' ')) {
    [final until, final fails, final busy] when DateTime.tryParse(until) != null => _Pause(DateTime.parse(until), int.tryParse(fails) ?? 0, busy: busy == 'busy'),
    _ => _none,
  };

  @override
  String toString() => '${until.toIso8601String()} $fails ${busy ? 'busy' : 'down'}';
}

/// The feed as the screens see it: when it was last read, whether it is being
/// read now, and what went wrong.
class Sync extends ChangeNotifier {
  Sync(this._store, this._library, {FeedClient Function(RemoteInfo info)? client, DateTime Function()? clock})
    : _client = client ?? ((info) => FeedClient(bases: feedBases(info))),
      _clock = clock ?? DateTime.now;

  final Store _store;
  final Library _library;
  final FeedClient Function(RemoteInfo info) _client;
  final DateTime Function() _clock;

  /// Opening the app again within this time doesn't read the feed again,
  /// or, while the day's edition is awaited, within the second.
  static const _settled = Duration(minutes: 10), _awaited = Duration(minutes: 5);

  Future<SyncReport>? _running;
  DateTime? _last, _tried;
  bool _front = false;
  Timer? _next;
  RemoteInfo _info = RemoteInfo.none;
  SyncReport? _report;
  bool _full = false;

  bool get running => _running != null;

  /// The last time the feed's list was known to be current.
  DateTime? get last => _last;
  RemoteInfo get info => _info;

  /// What the last round brought; null before the first one has ended.
  SyncReport? get report => _report;

  /// Nothing could be stored lately, as on a phone without room. A round that
  /// broke off so has no report.
  bool get full => _full;

  /// Not if it was only that the check in the background was writing.
  static bool _isFull(Exception e) => !'$e'.contains('locked');

  /// What earlier runs of the app knew.
  Future<void> load() async {
    _info = await FeedSync.savedInfo(_store);
    _last = DateTime.tryParse(await _store.meta('syncedAt') ?? '')?.toLocal();
    notifyListeners();
  }

  /// When the app comes to the front.
  Future<void> resume() async {
    _front = true;
    await load();
    await _library.refresh();
    final tried = _tried, wait = _awaitingToday() ? _awaited : _settled;
    if (tried == null || _clock().difference(tried).abs() > wait) {
      await _look();
    } else {
      _plan();
    }
  }

  /// When the app leaves the front. A round on its way goes on.
  void pause() {
    _front = false;
    _next?.cancel();
  }

  /// While the app stays open it looks for the day's edition by itself.
  void _plan() {
    _next?.cancel();
    final wait = _front ? FeedSync.nextLook(_clock(), latest: _library.latest?.key) : null;
    _next = wait == null ? null : Timer(wait, () => unawaited(_look()));
  }

  /// A round nobody has asked for. The pages say what went wrong (see [full]).
  Future<void> _look() async {
    try {
      await run();
    } on Exception {
      return;
    }
  }

  /// It is past eight and the phone doesn't have the day's edition.
  bool _awaitingToday() {
    final now = toDhaka(_clock());
    final latest = _library.latest;
    return now.hour >= 8 && (latest == null || isoDay(latest.date) != isoDay(now));
  }

  /// Reads the feed now; a round already on its way is joined.
  Future<SyncReport> run({String? want, bool pulled = false}) {
    final going = _running;
    if (going != null) return going;
    final round = _round(want, pulled).whenComplete(() {
      _running = null;
      _plan();
      notifyListeners();
    });
    _running = round;
    notifyListeners();
    return round;
  }

  Future<SyncReport> _round(String? want, bool pulled) async {
    _tried = _clock();
    final client = _client(_info);
    try {
      final sync = FeedSync(_store, client, clock: _clock);
      var dirty = false;
      Timer? soon;
      final report = await sync.run(
        want: want,
        pulled: pulled,
        onStored: () {
          // The first new edition shows at once, a long archive in steps.
          dirty = true;
          soon ??= Timer(const Duration(milliseconds: 400), () {
            soon = null;
            dirty = false;
            unawaited(_library.refresh());
          });
        },
      );
      soon?.cancel();
      _report = report;
      _full = false;
      if (dirty || report.stored || report.listed) await _library.refresh();
      await load();
      return report;
    } on Exception catch (e) {
      _full = _isFull(e);
      rethrow;
    } finally {
      client.close();
    }
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  /// One edition the archive lists but the phone doesn't have.
  Future<Edition?> fetch(String key) async {
    final client = _client(_info);
    try {
      final edition = await FeedSync(_store, client, clock: _clock).fetch(key);
      if (edition != null) {
        _full = false;
        await _library.refresh();
      }
      return edition;
    } on Exception catch (e) {
      _full = _isFull(e);
      return null;
    } finally {
      client.close();
    }
  }
}
