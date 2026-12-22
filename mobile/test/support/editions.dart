import 'dart:convert';

import 'package:bcs_daily_news/data/models.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app.dart';
import 'data.dart';

/// The bundled edition of [day] in December 2026 with other parts, as the
/// text of its file.
String editionLike(int day, Map<String, Object?> changes) => jsonEncode({...seedEditions[22 - day], ...changes});

extension FeedOf on TestApp {
  /// Puts the edition in [text] on the phone, as the background check does.
  Future<void> put(String text) async {
    await tester.runAsync(() async {
      await boot.store.putEdition(Edition.fromJson(jsonDecode(text)), text);
      await library.refresh();
    });
    await settle();
  }

  /// Reads the feed once, as the app does by itself.
  Future<void> sync() async {
    await tester.runAsync(boot.sync.run);
    await settle();
  }

  /// Serves the bundled editions but for the newest [without], or [texts],
  /// and what the owner tells the app. Each list is later than the one before.
  void serve({int without = 0, Object? app, Iterable<String>? texts}) {
    final at = DateTime.utc(2026, 12, 22, 2, _lists++).toIso8601String();
    host.publish(texts ?? seedTexts.skip(without), '${at.substring(0, 19)}Z', app: app);
  }

  static int _lists = 0;

  /// Taps [what] where it stands; [tap] would scroll it to the top first. What
  /// that asks of the feed takes its own time.
  Future<void> press(Finder what) async {
    await tester.tap(what);
    await settle();
    for (var i = 0; i < 20 && boot.sync.running; i++) {
      await settle();
    }
  }

  /// The names of all buttons, in the order TalkBack goes through them. What
  /// calls itself a button must be one without the screen too. Needs
  /// [WidgetTester.ensureSemantics].
  List<String> buttons() {
    final all = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        if (node.getSemanticsData() case final data when data.flagsCollection.isButton) data,
    ];
    final names = [for (final data in all) '${data.label}${data.tooltip}'.split('\n').first];
    for (final (i, data) in all.indexed) {
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: names[i]);
    }
    return names;
  }

  /// Leaves the app and comes back to it, as the phone tells it.
  Future<void> leaveAndReturn() async {
    for (final s in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle();
  }
}

/// Where a newer version is, as the feed says it.
const updatePage = 'https://play.google.com/store/apps/details?id=net.shahriarahmed.bcsdailynews';
