import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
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
    this.sure = true,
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
  /// when one did answer.
  final bool answered;

  /// A host gave the list as it is now: what it doesn't name isn't there yet.
  final bool current;

  /// And that was the first address, or GitHub's, which is where the feed is
  /// written. The others may be half a day behind.
  final bool sure;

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

  /// Those that said nothing (see FeedSync._settle).
  final silent = <Uri>{};
  final void Function()? onStored;
  final fresh = <String>[], changed = <String>[];

  /// Editions of which every host had only an older version.
  int old = 0;
  bool answered, busy;
  bool current = false, sure = false, listed = false, needsUpdate = false, clockWrong = false;

  SyncReport get report => SyncReport(
    fresh: fresh..sort((a, b) => compareEditions(b, a)),
    changed: changed..sort((a, b) => compareEditions(b, a)),
    answered: answered,
    current: current,
    sure: sure,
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
/// What the reader could read is never taken off the phone (see
/// Store.putIndex).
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
      final wanted = await store.wanted(limit, now: now, before: pulled ? now : now.subtract(const Duration(minutes: 5)), rewritten: dhaka.subtract(_rewritten));
      var next = 0;
      Future<void> worker() async {
        // Files that aren't there cost little and say nothing of the others.
        // Old ones do: the hosts are still behind with all of them. One that
        // refuses isn't asked again, but the next may have everything.
        while (next < wanted.length && round.old < 2 && round.open.isNotEmpty && !round.needsUpdate) {
          final (:key, :hash) = wanted[next++];
          final got = await _edition(round, key, hash) != null;
          // Without a mark in the list, one that is here is asked for again.
          if (!got || hash == null) await store.setTried(key, now);
        }
      }

      // Not [...].wait: what it throws is no Exception, and a full phone is
      // one to the pages.
      await Future.wait([worker(), worker()]);
    }
    if (!pulled) await _forgive(round, now);
    await _settle(round);
    return round.report;
  }

  /// A host that kept the app waiting comes last from then on, which is never
  /// as long as another one answers. Now and then it gets a chance at the end
  /// of a round, where nobody waits for it.
  Future<void> _forgive(_Round round, DateTime now) async {
    for (final base in [...round.open]) {
      final p = _Pause.of(await store.meta('pause $base'));
      if (!p.silent || now.difference(p.until) < const Duration(hours: 6)) continue;
      await _ask(round, base, 'index.json', tag: _Mark.of(await store.meta('list $base'))?.tag, maxBytes: FeedClient.indexBytes);
    }
  }

  /// Asks for the list until a host has one that is no older than the
  /// phone's and names the [due] edition. If none does, the hosts may all be
  /// behind, or there is no edition: every one is asked, at most every
  /// quarter of an hour.
  Future<void> _list(_Round round, {required String today, required String due, required DateTime now}) async {
    // A list from after tomorrow can't be: taken at its word, it would shut
    // out every true one after it.
    final last = now.add(const Duration(days: 1)).toIso8601String();
    String possible(String at) => at.compareTo(last) > 0 ? '' : at;
    var known = possible(await store.meta('updatedAt') ?? '');
    final all = await _passed('comparedAt', const Duration(minutes: 15), now);
    for (final base in [...round.open]) {
      final mark = _Mark.of(await store.meta('list $base'));
      final answer = await _ask(round, base, 'index.json', tag: mark?.tag, maxBytes: FeedClient.indexBytes);
      String at;
      switch (answer) {
        case null || Missing():
          continue;
        case Unchanged():
          at = possible(mark!.at);
        case Fresh():
          final FeedIndex list;
          try {
            list = await _readList(answer.bytes);
          } on NewerSchemaException {
            round.needsUpdate = true;
            return;
          } on FormatException {
            await _down(round, base, const FeedTrouble('no list', status: 200));
            continue;
          }
          at = possible(list.updatedAt);
          final notes = {'list $base': answer.tag == null ? null : '$at ${answer.tag}'};
          if (at.compareTo(known) > 0 || known == '') {
            await store.putIndex(list, writtenAt: at, meta: {...notes, 'updatedAt': known = at, 'info': _settings(list.app)});
            round.listed = true;
          } else {
            await store.setMeta('list $base', notes['list $base']);
          }
      }
      if (at.compareTo(known) < 0) continue;
      if (base == client.bases.first || base.host == defaultBases.first.host) round.sure = true;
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

  // Not in the round's own function: the other isolate would be sent all of it.
  static Future<FeedIndex> _readList(Uint8List file) => Isolate.run(() => FeedIndex.fromJson(jsonDecode(utf8.decode(file))));

  /// Fetches an edition and stores it; null when no host has it. A file with
  /// another hash than the list's is an old copy: the next host is asked, and
  /// it is kept only where the phone has nothing.
  Future<Edition?> _edition(_Round round, String key, String? hash) async {
    PackedEdition? older;
    for (final base in [...round.open]) {
      final answer = await _ask(round, base, 'editions/$key.json', maxBytes: FeedClient.editionBytes);
      if (answer is! Fresh) continue;
      final PackedEdition file;
      try {
        file = await PackedEdition.of(answer.bytes, key);
      } on NewerSchemaException {
        round.needsUpdate = true;
        return null;
      } on FormatException {
        // With the right hash it is the feed's fault, not the host's.
        if (fileHash(answer.bytes) == hash) return null;
        await _down(round, base, const FeedTrouble('no edition', status: 200));
        continue;
      }
      if (hash == null) {
        // Without a mark in the list only the editions themselves say which
        // is the newer one.
        final mine = await store.edition(key);
        return mine != null && mine.rev > file.edition.rev ? mine : _put(round, file);
      }
      if (file.hash == hash) return _put(round, file);
      older ??= file;
    }
    if (older == null) return null;
    if (await store.hashOf(key) != null) {
      round.old++;
      return null;
    }
    return _put(round, older);
  }

  Future<Edition> _put(_Round round, PackedEdition file) async {
    final key = file.edition.key, mine = await store.hashOf(key);
    if (mine != file.hash) {
      await store.put([file]);
      (mine == null ? round.fresh : round.changed).add(key);
      round.onStored?.call();
    }
    return file.edition;
  }

  /// One edition the reader opens that isn't on the phone, and how the search
  /// for it went.
  Future<(Edition?, SyncReport)> fetch(String key) async {
    final round = _Round(await _hosts(true)), edition = await _edition(round, key, null);
    await _settle(round);
    return (edition, round.report);
  }

  /// Several of them, two at a time over the same connections, for as long as
  /// [wanted] says so. One may be gone from the feed; when two don't come, the
  /// rest wouldn't either.
  Future<SyncReport> fetchAll(List<String> keys, {bool Function()? wanted, void Function()? onStored}) async {
    final round = _Round(await _hosts(true), onStored: onStored);
    var next = 0, missed = 0;
    Future<void> worker() async {
      while (next < keys.length && missed < 2 && round.open.isNotEmpty && !round.needsUpdate && (wanted?.call() ?? true)) {
        if (await _edition(round, keys[next++], null) == null) missed++;
      }
    }

    await Future.wait([worker(), worker()]);
    await _settle(round);
    return round.report;
  }

  // ---- The hosts

  /// Those not in a pause, and whether one is because too many asked. After
  /// such a refusal a pull doesn't end the pause. No pause is longer than half
  /// an hour and a fifth (see _pause): one that seems to be is from a clock
  /// that ran ahead. A host that kept the app waiting for nothing comes last
  /// until it answers again.
  Future<({List<Uri> open, bool busy})> _hosts(bool pulled) async {
    final now = _clock().toUtc();
    final open = <Uri>[], last = <Uri>[];
    var busy = false;
    for (final base in client.bases) {
      final p = _Pause.of(await store.meta('pause $base'));
      if (p.until.isBefore(now) || p.until.difference(now) > const Duration(minutes: 36) || (pulled && !p.busy)) {
        (p.silent ? last : open).add(base);
      } else {
        busy |= p.busy;
      }
    }
    return (open: open + last, busy: busy);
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

  /// Not asked again in this round.
  Future<void> _down(_Round round, Uri base, FeedTrouble e) async {
    round.open.remove(base);
    e.silent ? round.silent.add(base) : await _pause(base, e);
  }

  /// At the end of a round: a host that said nothing while another one did
  /// answer is at fault itself, as where a provider lets nothing through to
  /// it. If none answered it was the connection, and that may be good again in
  /// a minute.
  Future<void> _settle(_Round round) async {
    if (!round.answered) return;
    for (final base in round.silent) {
      await _pause(base, const FeedTrouble('silent'));
    }
  }

  /// Later rounds ask it only after 2, 4, 8 … 30 minutes. What Retry-After
  /// says counts within the same limits: jsDelivr has asked for 38 hours and
  /// answered again after a minute. A fifth more or less, so that phones don't
  /// come back all at once.
  Future<void> _pause(Uri base, FeedTrouble e) async {
    final fails = _Pause.of(await store.meta('pause $base')).fails;
    final seconds = (e.retryAfter?.inSeconds ?? 60 * (2 << min(fails, 4))).clamp(60, 1800) * (0.8 + 0.4 * _random.nextDouble());
    await store.setMeta(
      'pause $base',
      _Pause(
        _clock().toUtc().add(Duration(seconds: seconds.round())),
        fails + 1,
        busy: e.busy,
        silent: e.silent,
      ).toString(),
    );
  }

  /// The note [key] is older than [time], or from a clock that ran ahead.
  Future<bool> _passed(String key, Duration time, DateTime now) async {
    final at = DateTime.tryParse(await store.meta(key) ?? '');
    return at == null || now.difference(at).abs() >= time;
  }

  /// The owner's settings as text. More than they could ever need is none at
  /// all: Android can't read a row above 2 MB again.
  static String? _settings(Object? app) {
    if (app is! Map) return null;
    try {
      final text = jsonEncode(app);
      return text.length > 16 * 1024 ? null : text;
    } on StackOverflowError {
      return null;
    }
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
  const _Pause(this.until, this.fails, {this.busy = false, this.silent = false});
  final DateTime until;
  final int fails;
  final bool busy, silent;

  static final _none = _Pause(DateTime.utc(2000), 0);

  static _Pause of(String? note) => switch (note?.split(' ')) {
    [final until, final fails, final why] when DateTime.tryParse(until) != null => _Pause(DateTime.parse(until), int.tryParse(fails) ?? 0, busy: why == 'busy', silent: why == 'silent'),
    _ => _none,
  };

  @override
  String toString() =>
      '${until.toIso8601String()} $fails ${busy
          ? 'busy'
          : silent
          ? 'silent'
          : 'down'}';
}

/// Has the library look while editions are still coming: soon after the first
/// one, which is the newest, then in longer steps.
class _Steps {
  _Steps(this._library);

  final Library _library;
  Timer? _next;
  var _wait = const Duration(milliseconds: 400);

  void take() => _next ??= Timer(_wait, () {
    _next = null;
    _wait = const Duration(seconds: 2);
    unawaited(_library.wake());
  });

  void end() => _next?.cancel();
}

/// The feed as the screens see it: when it was last read, whether it is being
/// read now, and what went wrong.
class Sync extends ChangeNotifier {
  /// [proxy] is asked before every round: the phone may be in another network.
  Sync(this._store, this._library, {Future<String?> Function()? proxy, FeedClient Function(RemoteInfo info)? client, DateTime Function()? clock})
    : _client = client == null ? ((info) async => FeedClient(bases: feedBases(info), proxy: await proxy?.call())) : ((info) async => client(info)),
      _clock = clock ?? DateTime.now;

  final Store _store;
  final Library _library;
  final Future<FeedClient> Function(RemoteInfo info) _client;
  final DateTime Function() _clock;

  /// Opening the app again within this time doesn't read the feed again,
  /// or, while the day's edition is awaited, within the second.
  static const _settled = Duration(minutes: 10), _awaited = Duration(minutes: 5);

  Future<SyncReport>? _running;
  DateTime? _last, _tried;

  /// The app is in front; and a connection was found during this round.
  bool _front = false, _found = false;
  Timer? _next;
  RemoteInfo _info = RemoteInfo.none;
  SyncReport? _report, _fetched;
  bool _full = false;

  bool get running => _running != null;

  /// The last time the feed's list was known to be current.
  DateTime? get last => _last;
  RemoteInfo get info => _info;

  /// What the last round brought; null before the first one has ended.
  SyncReport? get report => _report;

  /// How the last search for one edition went (see [fetch]).
  SyncReport? get fetched => _fetched;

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

  /// When the app comes to the front. That may be from the place where the
  /// reader has just switched the internet on: a round that reached nobody
  /// doesn't count, and costs nothing as long as there is no connection.
  Future<void> resume() async {
    _front = true;
    await load();
    await _library.wake();
    final tried = _tried, wait = _awaitingToday() ? _awaited : _settled;
    if (tried == null || _cutOff || _clock().difference(tried).abs() > wait) {
      await _look();
    } else {
      _plan();
    }
  }

  /// The last round reached nobody.
  bool get _cutOff => _report?.unreachable ?? false;

  /// The phone has found a connection. Who waits for one with the app open
  /// needn't do anything.
  void online() {
    if (running) {
      _found = true;
    } else if (_front && _cutOff) {
      // It says nothing any more.
      _report = null;
      unawaited(_look());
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
    // A timer can go off a touch too soon, and even a moment before its time
    // the edition isn't asked for by its name.
    _next = wait == null ? null : Timer(wait + const Duration(milliseconds: 20), () => unawaited(_look()));
  }

  /// The clock has turned while the app lies open: past midnight there is the
  /// next day's edition to look for.
  void turned() {
    if (!running) _plan();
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
    return now.hour >= 8 && _library.latest?.key != isoDay(now);
  }

  /// Reads the feed now; a round already on its way is joined.
  Future<SyncReport> run({String? want, bool pulled = false}) {
    final going = _running;
    if (going != null) return going;
    _found = false;
    final round = _round(want, pulled).whenComplete(() {
      _running = null;
      _plan();
      if (_found) online();
      notifyListeners();
    });
    _running = round;
    notifyListeners();
    return round;
  }

  Future<SyncReport> _round(String? want, bool pulled) async {
    _tried = _clock();
    final client = await _client(_info), steps = _Steps(_library);
    try {
      final report = await FeedSync(_store, client, clock: _clock).run(want: want, pulled: pulled, onStored: steps.take);
      _report = report;
      _full = false;
      await (report.listed ? _library.refresh() : _library.wake());
      await load();
      return report;
    } on Exception catch (e) {
      _full = _isFull(e);
      // Something may have come before the phone was full.
      await _library.wake();
      rethrow;
    } finally {
      steps.end();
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
    final client = await _client(_info);
    try {
      final (edition, report) = await FeedSync(_store, client, clock: _clock).fetch(key);
      _fetched = report;
      if (edition == null) return null;
      _full = false;
      await _library.wake();
      return await _library.edition(key) ?? edition;
    } on Exception catch (e) {
      _full = _isFull(e);
      return null;
    } finally {
      client.close();
    }
  }

  /// Several of them, for as long as [wanted] says so.
  Future<void> fetchAll(List<String> keys, {bool Function()? wanted}) async {
    final client = await _client(_info), steps = _Steps(_library);
    try {
      _fetched = await FeedSync(_store, client, clock: _clock).fetchAll(keys, wanted: wanted, onStored: steps.take);
      _full = false;
    } on Exception catch (e) {
      _full = _isFull(e);
    } finally {
      steps.end();
      client.close();
    }
    await _library.wake();
  }
}
