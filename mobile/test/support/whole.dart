import 'dart:convert';

import 'package:bcs_daily_news/boot.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/main.dart';
import 'package:bcs_daily_news/ui/routes.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data.dart';

/// The whole app as main() starts it, over the bundled editions. Every start
/// reads all from the database again, as a real one does:
///
///     final w = await Whole.start(tester);
///     w.go.story('2026-12-22');
///     await w.killAndReturn();
class Whole {
  Whole._(this.tester, this.app);

  final WidgetTester tester;
  final TestApp app;
  late Boot boot;
  final _syncs = <Sync>[];

  Library get library => boot.library;
  NavigatorState get nav => tester.state<NavigatorState>(find.byType(Navigator).first);
  Go get go => Go(nav);
  Quiz get today => Quiz.daily(library.latest!)!;

  /// The newest [without] editions are not on the phone.
  static Future<Whole> start(WidgetTester tester, {DateTime? now, int without = 0, Map<String, Object> settings = const {}, Size size = const Size(360, 800)}) async {
    final app = await TestApp.open(tester, settings: settings, now: now, without: without);
    final w = Whole._(tester, app);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 48);
    addTearDown(() {
      // The app's own looks at the feed end with it.
      for (final s in w._syncs) {
        s.pause();
      }
      tester.view.reset();
    });
    await w._read();
    await w._turn(AppLifecycleState.resumed);
    WidgetsBinding.instance.deferFirstFrame();
    await tester.pumpWidget(Start(open: ({afresh = false}) => Future.value(w.boot)));
    await app.settle();
    return w;
  }

  Future<void> _read() async => tester.runAsync(() async {
    for (final s in _syncs) {
      s.pause();
    }
    final store = app.boot.store, library = Library(store, clock: () => app.now);
    await library.load();
    final sync = Sync(store, library, client: (_) => clientOf([app.host]), clock: () => app.now);
    await sync.load();
    _syncs.add(sync);
    boot = Boot(store: store, settings: await Settings.load(), library: library, sync: sync, version: '1.0.0', build: 1);
  });

  Future<void> _turn(AppLifecycleState to) => tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/lifecycle', const StringCodec().encodeMessage('$to'), (_) {});

  /// Android ends the app in the background, [meanwhile] something happens,
  /// and the reader comes back.
  Future<void> killAndReturn({Future<void> Function()? meanwhile}) async {
    if (meanwhile != null) await tester.runAsync(meanwhile);
    await _read();
    WidgetsBinding.instance.deferFirstFrame();
    await tester.restartAndRestore();
    await app.settle();
    await app.settle();
  }

  /// The app goes to the back and comes to the front again.
  Future<void> away([Future<void> Function()? meanwhile]) async {
    for (final s in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      await _turn(s);
    }
    if (meanwhile != null) await tester.runAsync(meanwhile);
    for (final s in const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      await _turn(s);
    }
    await app.settle();
    await app.settle();
  }

  Future<void> show(ShellTab t) => app.tap(find.bySemanticsLabel('${t.label}, ট্যাব'));

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await app.settle();
  }

  /// The bundled edition [key] comes again with other contents.
  Future<void> correct(String key, Map<String, Object?> Function(Map<String, Object?> e) change) async {
    final text = jsonEncode(change((jsonDecode(jsonEncode(seedEditions.firstWhere((e) => e['key'] == key))) as Map).cast()));
    await tester.runAsync(() async {
      await boot.store.putEdition(Edition.fromJson(jsonDecode(text)), text);
      await library.refresh();
    });
    await app.settle();
  }

  /// Answers the first [n] questions of a quiz, or all.
  Future<void> answer(String quiz, int Function(int i, Mcq q) choice, {int? n}) async {
    await tester.runAsync(() async {
      final asked = (await library.quiz(quiz))!;
      for (final (i, q) in asked.questions.take(n ?? asked.questions.length).indexed) {
        await library.answer(asked, q, choice(i, q));
      }
    });
    await app.settle();
  }
}

int right(int i, Mcq q) => q.answer;
int wrong(int i, Mcq q) => (q.answer + 1) % q.options.length;
