import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:bcs_daily_news/app.dart';
import 'package:bcs_daily_news/boot.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/services/notices.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/routes.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data.dart';
import 'shots.dart';

/// A text of the feed on the page, or a [part] of one, whichever of its spaces
/// keep a line together there.
Finder feedText(String text, {bool part = false}) {
  String plain(String s) => s.replaceAll('\u00A0', ' ');
  final wanted = plain(text);
  return find.byWidgetPredicate((w) {
    final said = switch (w) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      _ => null,
    };
    return said != null && (part ? plain(said).contains(wanted) : plain(said) == wanted);
  }, description: 'the words "$text"');
}

/// A text that is there to be seen: some keep a place free until they are.
Finder seen(String text) => find.byElementPredicate((e) => e.widget is Text && (e.widget as Text).data == text && Visibility.of(e), description: 'the word "$text", visible');

/// The app with the bundled editions on the phone, a feed in memory and a
/// clock that stands still, to show any page in:
///
///     final app = await TestApp.open(tester);
///     await app.show(const ArchivePage());
///     await app.shot('archive_light');
class TestApp {
  TestApp._(this.tester, this.boot, this.notices, this.host, this._now);

  final WidgetTester tester;
  final Boot boot;
  final FakeNotices notices;

  /// The feed's only host. It has nothing to give until a test publishes
  /// something: `app.host.publish(seedTexts, '2026-12-22T02:00:40Z')`.
  final FakeHost host;
  final List<DateTime> _now;
  DateTime get now => _now.first;
  set now(DateTime t) => _now[0] = t;

  Library get library => boot.library;
  Settings get settings => boot.settings;

  /// Links and shares the pages sent out.
  final links = <Uri>[];
  final shares = <ShareParams>[];

  GlobalKey<NavigatorState> navigator = GlobalKey();
  final _picture = GlobalKey();

  Go get go => Go(navigator.currentState!);

  /// [now] is nine in the morning of 22 December 2026 in Dhaka unless given,
  /// the newest bundled edition's day. The newest [without] editions are not
  /// on the phone. [settings] are the stored preferences, [fromPlay] who
  /// installed the app.
  /// [before] is an address that is asked before [host].
  static Future<TestApp> open(WidgetTester tester, {DateTime? now, int without = 0, Map<String, Object> settings = const {}, bool fromPlay = false, FakeHost? before}) async {
    SharedPreferences.setMockInitialValues({'welcomed': true, ...settings});
    final clock = [now ?? DateTime.utc(2026, 12, 22, 3)];
    final host = FakeHost('raw.example');
    late final Store store;
    late final Boot boot;
    late final FakeNotices notices;
    await tester.runAsync(() async {
      store = await memoryStore();
      await store.putEditions([for (final t in seedTexts.skip(without)) (Edition.fromJson(jsonDecode(t)), t)]);
      final prefs = await Settings.load();
      final library = Library(store, clock: () => clock.first);
      await library.load();
      final sync = Sync(store, library, client: (_) => clientOf([?before, host]), clock: () => clock.first);
      await sync.load();
      notices = FakeNotices(prefs);
      boot = Boot(store: store, settings: prefs, library: library, sync: sync, version: '1.0.0', build: 1, fromPlay: fromPlay);
    });
    final app = TestApp._(tester, boot, notices, host, clock);
    outside.doubleTap = Duration.zero;
    outside.launcher = (uri, _) async {
      app.links.add(uri);
      return true;
    };
    outside.sharer = (params) async => app.shares.add(params);
    return app;
  }

  /// Shows [page] as the app's first page, or the app itself without one, on
  /// a phone of [size] (360 x 800 is a common cheap one, 320 the narrowest).
  /// [textScale] is the phone's text size, [bold] its bold-text setting,
  /// [still] its setting without animations, [ratio] how many pixels it has
  /// to a dp.
  Future<void> show(Widget? page, {bool dark = false, Size size = const Size(360, 800), double textScale = 1, bool bold = false, bool still = false, double ratio = 2}) async {
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    tester.view.padding = tester.view.viewPadding = FakeViewPadding(top: 24 * ratio);
    tester.platformDispatcher
      ..platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light
      ..textScaleFactorTestValue = textScale
      ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(boldText: bold, disableAnimations: still);
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher
        ..clearPlatformBrightnessTestValue()
        ..clearTextScaleFactorTestValue()
        ..clearAccessibilityFeaturesTestValue();
    });
    // Nothing of a page shown before may live on in the new one.
    navigator = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: _picture,
        child: App(key: ObjectKey(navigator), boot: boot, notices: notices, navigator: navigator, home: page),
      ),
    );
    await settle();
  }

  /// The shapes a page must look right in: a common phone by day and at
  /// night, the narrowest one, large and bold text on it, and a phone held
  /// sideways.
  static const shapes = [
    (name: 'light', dark: false, size: Size(360, 800), scale: 1.0, bold: false),
    (name: 'dark', dark: true, size: Size(360, 800), scale: 1.0, bold: false),
    (name: 'narrow', dark: false, size: Size(320, 568), scale: 1.15, bold: false),
    (name: 'large', dark: false, size: Size(320, 640), scale: 2.0, bold: true),
    (name: 'sideways', dark: true, size: Size(800, 360), scale: 1.0, bold: false),
  ];

  /// Shows [page] in each of the [shapes], does [then] on it, and expects that
  /// nothing overflows and that everything to press is large enough, has a
  /// name and can be pressed by a screen reader too. Saves the pictures
  /// `NAME_light`, `NAME_dark` and so on.
  Future<void> everyShape(Widget? page, String name, {Future<void> Function()? then}) async {
    final semantics = tester.ensureSemantics();
    for (final s in shapes) {
      await show(page, dark: s.dark, size: s.size, textScale: s.scale, bold: s.bold);
      await then?.call();
      await shot('${name}_${s.name}');
      expect(tester.takeException(), isNull, reason: '$name, ${s.name}');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline), reason: '$name, ${s.name}');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: '$name, ${s.name}');
      expect(_deadButtons(), isEmpty, reason: '$name, ${s.name}: a screen reader calls these buttons, but can\'t press them');
      expect(_saidTooEarly(), isEmpty, reason: '$name, ${s.name}: a screen reader says these before what stands above them');
    }
    semantics.dispose();
  }

  /// Texts that TalkBack reads before others which stand above them. Flutter
  /// melts plain texts into the block around them, and that is read before
  /// anything in it that stands by itself: the facts before their headline.
  List<String> _saidTooEarly() {
    SemanticsNode? speaker(RenderObject? object) {
      while (object != null) {
        final node = object.debugSemantics;
        if (node != null && !node.isMergedIntoParent) return node;
        object = object.parent;
      }
      return null;
    }

    final texts = <({String words, Rect at, SemanticsNode node})>[];
    for (final e in find.byType(RichText).evaluate()) {
      final box = e.renderObject! as RenderBox, words = (e.widget as RichText).text.toPlainText(includePlaceholders: false).trim();
      final node = speaker(box);
      if (words.isEmpty || node == null || !node.getSemanticsData().label.contains(words)) continue;
      texts.add((words: words, at: box.localToGlobal(Offset.zero) & box.size, node: node));
    }
    bool holds(SemanticsNode outer, SemanticsNode? inner) {
      for (var n = inner?.parent; n != null; n = n.parent) {
        if (identical(n, outer)) return true;
      }
      return false;
    }

    return [
      for (final early in texts)
        for (final late in texts)
          if (late.at.top + 4 < early.at.top && holds(early.node, late.node)) '"${early.words}" before "${late.words}"',
    ];
  }

  List<String> _deadButtons() {
    final found = <String>[];
    bool visit(SemanticsNode node) {
      final said = node.getSemanticsData();
      if (!node.isMergedIntoParent && said.flagsCollection.isButton && said.flagsCollection.isEnabled != Tristate.isFalse && !said.hasAction(SemanticsAction.tap)) found.add(said.label);
      node.visitChildren(visit);
      return true;
    }

    visit(tester.binding.renderViews.single.owner!.semanticsOwner!.rootSemanticsNode!);
    return found;
  }

  /// Lets the page read what it needs and come to rest.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The same until [done]: for work that takes its time, such as a picture
  /// that is drawn and written to a file.
  Future<void> waitFor(bool Function() done) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settle();
  }

  Future<void> tap(Finder what) async {
    await tester.ensureVisible(what);
    await tester.pump();
    await tester.tap(what);
    await settle();
  }

  /// With SHOTS_DIR set, saves a picture of what is shown.
  Future<void> shot(String name) => savePicture(tester, _picture, name, tester.view.devicePixelRatio);
}

/// The notices without a phone: it notes what was asked for.
class FakeNotices extends Notices {
  FakeNotices(super.settings);

  bool isAllowed = true;

  /// The evening's channel, where the phone treats it unlike the morning's.
  bool? isEveningAllowed;
  bool isPunctual = true;

  /// 'allow', 'openSettings', 'askPunctual'.
  final asked = <String>[];

  @override
  Future<bool> allowed() async => isAllowed;
  @override
  Future<bool> eveningAllowed() async => isEveningAllowed ?? isAllowed;
  @override
  Future<bool> punctual() async => isPunctual;
  @override
  Future<void> allow() async => asked.add('allow');
  @override
  Future<void> askPunctual() async => asked.add('askPunctual');
  @override
  Future<void> openSettings() async => asked.add('openSettings');
}
