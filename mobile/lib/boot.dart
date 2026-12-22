/// Getting ready: what must be there before the first page is drawn.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sqflite/sqflite.dart';

import 'data/feed.dart';
import 'data/library.dart';
import 'data/models.dart';
import 'data/settings.dart';
import 'data/store.dart';
import 'data/sync.dart';
import 'services/device.dart';

/// Everything the pages work with.
class Boot {
  const Boot({required this.store, required this.settings, required this.library, required this.sync, required this.version, required this.build, this.fromPlay = false});

  final Store store;
  final Settings settings;
  final Library library;
  final Sync sync;

  /// "1.0.0", and the number behind it that rises with every release.
  final String version;
  final int build;

  /// Google Play installed it, and lets it be renewed from there only.
  final bool fromPlay;

  /// [afresh]: see [Store.open].
  static Future<Boot> open({bool afresh = false}) async {
    await trustNewerRoots(rootBundle);
    final (app, settings, store) = await (PackageInfo.fromPlatform(), Settings.load(), getDatabasesPath().then((folder) => Store.open(factory: databaseFactory, folder: folder, afresh: afresh))).wait;
    try {
      return await ready(store, settings, version: app.version, build: int.tryParse(app.buildNumber) ?? 0, fromPlay: app.installerStore == 'com.android.vending');
    } on Object {
      await store.close();
      rethrow;
    }
  }

  static Future<Boot> ready(Store store, Settings settings, {AssetBundle? assets, String version = '1.0.0', int build = 1, bool fromPlay = false}) async {
    // This file isn't in the phone's backup, the settings are: without the
    // mark they have come from another phone, or from an earlier installation.
    if (await store.meta('phone') == null) {
      await settings.forgetPhone();
      await store.setMeta('phone', '1');
    }
    await plant(store, assets ?? rootBundle, build: build);
    final library = Library(store);
    await library.load();
    final sync = Sync(
      store,
      library,
      proxy: () async {
        final proxy = await Device.proxyTo(defaultBases.first);
        await settings.setProxy(proxy);
        return proxy;
      },
    );
    await sync.load();
    return Boot(store: store, settings: settings, library: library, sync: sync, version: version, build: build, fromPlay: fromPlay);
  }
}

/// Puts the bundled editions on the phone, so that there is something to read
/// at once and without a connection. One the phone already has stays as it is,
/// unless it has been corrected since. Once for each [build] of the app, since
/// only a new one brings other editions.
Future<void> plant(Store store, AssetBundle assets, {required int build}) async {
  const mark = 'planted';
  if (await store.meta(mark) == '$build') return;
  final have = await store.stored();
  final seed = jsonDecode(await assets.loadString('assets/seed/editions.json', cache: false)) as Map;
  await store.putEditions([
    // Each is the text of the feed's own file, so that its hash is the feed's
    // and it isn't fetched again.
    for (final text in (seed['editions'] as List).cast<String>())
      if (Edition.fromJson(jsonDecode(text)) case final e when !have.contains(e.key) || ((await store.edition(e.key))?.rev ?? 0) < e.rev) (e, text),
  ]);
  await store.setMeta(mark, '$build');
}
