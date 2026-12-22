/// The check for the day's edition while the app is closed.
library;

import 'dart:math';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:workmanager/workmanager.dart';

import '../core/bn.dart';
import '../data/feed.dart';
import '../data/settings.dart';
import '../data/store.dart';
import '../data/sync.dart';
import 'device.dart';
import 'notices.dart';

/// The hour of the day from which a check no longer asks.
const _until = 16;

/// One check for each of the next three mornings, at 8:06 plus up to nine
/// minutes, so that not every phone asks at once. Planned at every start of
/// the app and by each check itself, so that it goes on when the app isn't
/// opened for a while.
Future<void> planChecks(Settings settings, {DateTime Function() clock = DateTime.now}) async {
  for (final (key, wait) in dueChecks(toDhaka(clock()), settings.notified ?? '')) {
    await Workmanager().registerOneOffTask(
      'edition-$key',
      'edition',
      inputData: {'key': key},
      initialDelay: wait,
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      backoffPolicy: BackoffPolicy.linear,
      backoffPolicyDelay: const Duration(minutes: 15),
    );
  }
}

/// Which mornings still need a check, and how long from [now] (in Dhaka).
List<(String, Duration)> dueChecks(DateTime now, String notified) => [
  for (var i = 0; i < 3; i++)
    if (DateTime.utc(now.year, now.month, now.day + i) case final day when isoDay(day).compareTo(notified) > 0 && (i > 0 || now.hour < _until))
      if (day.add(Duration(hours: 8, minutes: 6, seconds: Random().nextInt(540))).difference(now) case final wait)
        // Past its time the reader has the app open, which asks by itself.
        (isoDay(day), wait.isNegative ? const Duration(minutes: 15) : wait),
];

/// Runs in an engine of its own, in the app's process. The phone keeps a mark
/// of this function's name and file: both must stay as they are.
@pragma('vm:entry-point')
void backgroundMain() {
  Store? store;
  Workmanager().executeTask(
    (task, input) async {
      try {
        final settings = await Settings.load();
        await settings.reload();
        await planChecks(settings);
        await trustNewerRoots(rootBundle);
        final own = store = await Store.open(factory: databaseFactory, folder: await getDatabasesPath(), shared: false);
        final client = FeedClient(bases: feedBases(await FeedSync.savedInfo(own)));
        try {
          return await checkEdition(input!['key'] as String, store: own, client: client, notices: Notices(settings));
        } finally {
          client.close();
        }
      } catch (_) {
        // Tried again; an error passed on would end it for the day.
        return false;
      } finally {
        await store?.close();
      }
    },
    // The engine goes away after this, and nothing else would close the
    // files: a write left open would keep the app from writing.
    onTaskStopped: (_, _) async => store?.close(),
  );
}

/// True when there is nothing left to do for [key].
Future<bool> checkEdition(String key, {required Store store, required FeedClient client, required Notices notices, DateTime Function() clock = DateTime.now}) async {
  final now = toDhaka(clock());
  if (isoDay(now) != key || now.hour >= _until) return true;
  // The app was open after it came out.
  if (await store.hashOf(key) != null) return true;
  final edition = await FeedSync(store, client, clock: clock).fetch(key);
  if (edition == null) return false;
  await notices.announce(edition);
  await notices.armEvening(skipToday: edition.mcqs.isEmpty);
  return true;
}
