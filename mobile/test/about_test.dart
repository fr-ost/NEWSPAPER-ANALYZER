import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/feed.dart' show defaultBases;
import 'package:bcs_daily_news/data/models.dart' show Json;
import 'package:bcs_daily_news/services/licences.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/pages/about_page.dart';
import 'package:bcs_daily_news/ui/pages/contact_page.dart';
import 'package:bcs_daily_news/ui/pages/developer_page.dart';
import 'package:bcs_daily_news/ui/pages/licences_page.dart';
import 'package:bcs_daily_news/ui/pages/privacy_page.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import 'support/app.dart';

/// Over the app, and in the app an address belongs to.
const _browser = LaunchMode.inAppBrowserView;
const _ownApp = LaunchMode.externalApplication;

void main() {
  /// What was opened, and how.
  final opened = <(String, LaunchMode)>[];

  /// What was copied.
  final copied = <String>[];

  Future<TestApp> open(WidgetTester tester) async {
    final app = await TestApp.open(tester);
    opened.clear();
    copied.clear();
    outside.launcher = (uri, mode) async {
      opened.add(('$uri', mode));
      return true;
    };
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map<Object?, Object?>)['text']! as String);
      return null;
    });
    return app;
  }

  /// A screen long enough for all of any of these pages.
  const whole = Size(360, 14000);
  final page = find.byType(ListView);
  Finder within(Finder what) => find.descendant(of: page, matching: what);

  /// All texts on the page from top to bottom, without the places where a
  /// long address may be broken.
  List<String> texts(WidgetTester tester) => [for (final t in tester.widgetList<Text>(within(find.byType(Text)))) (t.data ?? t.textSpan!.toPlainText()).replaceAll('\u200B', '')];

  /// Everything on the page to press.
  Finder pressable() => within(find.byWidgetPredicate((w) => w is InkWell && w.onTap != null));

  /// The guidelines the tests know don't look at links.
  void expectLargeEnough(WidgetTester tester) {
    expect(pressable(), findsWidgets);
    for (final e in pressable().evaluate()) {
      expect(e.size!.height, greaterThanOrEqualTo(48));
      expect(e.size!.width, greaterThanOrEqualTo(48));
    }
  }

  group('about the app', () {
    testWidgets('it fits every shape', (tester) async {
      final app = await open(tester);
      await app.everyShape(const AboutPage(), 'about');
      await app.show(const AboutPage(), size: const Size(360, 1880));
      await app.shot('about_whole');
      for (final scale in [1.0, 2.0]) {
        await app.show(const AboutPage(), size: whole, textScale: scale);
        expect(tester.takeException(), isNull);
        expectLargeEnough(tester);
      }
    });

    testWidgets('it says what the app is, whose it is not, and how it is made', (tester) async {
      final app = await open(tester);
      await app.show(const AboutPage(), size: whole);
      final all = texts(tester);
      for (final text in [
        'প্রাত্যহিক',
        'বিসিএস দৈনিক ব্রিফিং',
        'সংস্করণ ১.০.০',
        S.aboutNotGovTitle,
        S.aboutNotGov,
        S.aboutOfficialTitle,
        S.aboutAiTitle,
        S.aboutAi,
        S.aboutSourcesTitle,
        S.aboutSources,
      ]) {
        expect(all, contains(text));
      }
      expect(all.join(' '), allOf(contains(S.onb1), contains(S.onb3)));
      // The same name in the phone's list of open apps and under the icon.
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'প্রাত্যহিক');
      expect(File('android/app/src/main/res/values/strings.xml').readAsStringSync(), contains('<string name="app_name" translatable="false">প্রাত্যহিক</string>'));
    });

    testWidgets('its links open the right places', (tester) async {
      final app = await open(tester);
      await app.show(const AboutPage(), size: whole);
      for (final (words, address, mode) in [
        (S.aboutOfficial, 'https://bpsc.gov.bd', _browser),
        for (final (name, home) in publishers) (name, '$home', _browser),
        ('shahriar.bmb@gmail.com', 'mailto:shahriar.bmb@gmail.com', _ownApp),
        (S.setChannel, 'https://t.me/BCSDailyNews', _ownApp),
        (S.setBot, 'https://t.me/BCSNWZ_bot', _ownApp),
      ]) {
        await app.tap(find.text(words));
        expect(opened.last, (address, mode), reason: words);
      }
      expect(opened, hasLength(4 + publishers.length));
    });

    testWidgets('the publishers are those of the contact page', (tester) async {
      final text = jsonDecode(File('assets/legal.json').readAsStringSync()) as Json;
      final links = [
        for (final block in ((text['contact']! as Json)['bn']! as List).cast<Json>())
          if (block['t'] == 'li')
            for (final span in (block['s']! as List).cast<Json>())
              if (span['u'] case final String address) (span['x'], address),
      ];
      expect([for (final (name, home) in publishers) (name, '$home')], links.skipWhile((l) => l.$1 != publishers.first.$1));
    });

    testWidgets('its rows open the other pages, once, and Back returns to the same place', (tester) async {
      final app = await open(tester);
      await app.show(null);
      app.go.about();
      await app.settle();
      for (final (words, type) in [(S.aboutContact, ContactPage), (S.setPrivacy, PrivacyPage), (S.setLicences, LicencesPage), (S.meDeveloper, DeveloperPage)]) {
        await tester.scrollUntilVisible(find.text(words), 200, scrollable: find.byType(Scrollable).last);
        await tester.pump();
        final place = tester.getTopLeft(find.text(words));
        await tester.tapAt(place + const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(place + const Offset(4, 4));
        await app.settle();
        expect(find.byType(type), findsOneWidget);
        await app.tap(find.byTooltip('ফিরে যান').last);
        expect(find.byType(type), findsNothing);
        expect(tester.getTopLeft(find.text(words)), place);
      }
      await app.tap(find.byTooltip('ফিরে যান'));
      expect(find.byType(Shell), findsOneWidget);
    });

    testWidgets('sharing the app, also when it fails', (tester) async {
      final app = await open(tester);
      await app.show(const AboutPage(), size: whole);
      await app.tap(find.text(S.setShareApp));
      expect(app.shares.single.text, allOf(startsWith('প্রাত্যহিক: '), contains('https://t.me/BCSDailyNews')));
      outside.sharer = (_) async => throw PlatformException(code: 'no');
      await app.tap(find.text(S.setShareApp));
      expect(find.text(S.errShare), findsOneWidget);
    });
  });

  group('the privacy policy and the contact page', () {
    final all = jsonDecode(File('assets/legal.json').readAsStringSync()) as Json;
    const pages = [('privacy', PrivacyPage()), ('contact', ContactPage())];

    /// The headings, paragraphs and entries of one of them, as written.
    List<String> blocksOf(String name, String language) => [for (final block in ((all[name]! as Json)[language]! as List).cast<Json>()) (block['s']! as List).cast<Json>().map((s) => s['x']).join()];

    testWidgets('they fit every shape', (tester) async {
      final app = await open(tester);
      for (final (name, legal) in pages) {
        await app.everyShape(legal, name);
        for (final scale in [1.0, 2.0]) {
          await app.show(legal, size: whole * 2, textScale: scale);
          expect(tester.takeException(), isNull);
          expectLargeEnough(tester);
        }
        await app.show(legal, size: const Size(360, 1400));
        await app.shot('${name}_whole');
        await app.tap(find.text('English'));
        await app.shot('${name}_english');
      }
    });

    testWidgets('they stand word for word, in both languages', (tester) async {
      final app = await open(tester);
      for (final (name, legal) in pages) {
        await app.show(legal, size: whole);
        for (final language in ['bn', 'en']) {
          if (language == 'en') await app.tap(find.text('English'));
          final blocks = blocksOf(name, language);
          if (name == 'privacy') blocks.insert(1, language == 'bn' ? 'সংস্করণ ১.০ · ২২ ডিসেম্বর ২০২৬' : 'Version 1.0 · 22 December 2026');
          expect(texts(tester), blocks, reason: '$name, $language');
        }
      }
    });

    test('they name the servers, a button and everyday words as the app does', () {
      final servers = RegExp([for (final base in defaultBases) RegExp.escape(base.host)].join('.*'), dotAll: true);
      for (final language in ['bn', 'en']) {
        expect(blocksOf('privacy', language).join('\n'), allOf(contains(servers), contains('"${S.storyReport}"')), reason: language);
      }
      for (final (name, _) in pages) {
        // One heading gives the English word too.
        expect(blocksOf(name, 'bn').join('\n').replaceAll('(AI)', ''), isNot(contains(RegExp(r'ই-মেইল|\bAI\b|PDF'))), reason: name);
      }
    });

    testWidgets('every link in them opens its address', (tester) async {
      final app = await open(tester);
      for (final (name, legal) in pages) {
        await app.show(legal, size: whole);
        for (final language in ['bn', 'en']) {
          if (language == 'en') await app.tap(find.text('English'));
          // The version stands between the title and the rest.
          final shown = tester.widgetList<Text>(within(find.byType(Text))).where((t) => t.textSpan != null).toList();
          for (final (i, block) in ((all[name]! as Json)[language]! as List).cast<Json>().indexed) {
            final spans = (block['s']! as List).cast<Json>();
            final text = find.byWidget(shown[i]), parts = (shown[i].textSpan! as TextSpan).children!.cast<TextSpan>();
            final paragraph = tester.renderObject<RenderParagraph>(find.descendant(of: text, matching: find.byType(RichText)));
            // An entry of a list with one link can be pressed anywhere, such as
            // at its first words.
            final anywhere = block['t'] == 'li' && spans.where((s) => s['u'] != null).length == 1;
            var at = 0;
            for (final (j, span) in spans.indexed) {
              if (span['u'] case final String address) {
                final words = anywhere ? TextSelection(baseOffset: 0, extentOffset: parts.first.text!.length) : TextSelection(baseOffset: at, extentOffset: at + parts[j].text!.length);
                opened.clear();
                await tester.tapAt(paragraph.localToGlobal(paragraph.getBoxesForSelection(words).first.toRect().center));
                await tester.pump(const Duration(milliseconds: 400));
                expect(opened, [(address, address.startsWith('mailto:') ? _ownApp : _browser)], reason: '$name, $language, ${span['x']}');
              }
              at += parts[j].text!.length;
            }
          }
        }
      }
    });

    testWidgets('a double tap on a link opens it once', (tester) async {
      final app = await open(tester);
      outside.doubleTap = const Duration(seconds: 1);
      await app.show(const AboutPage(), size: whole);
      await tester.tap(find.text(S.setChannel));
      await tester.tap(find.text(S.setChannel));
      await tester.tap(find.text(S.setBot));
      await app.settle();
      expect(opened, [('$channelUrl', _ownApp), ('$botUrl', _ownApp)]);
      // Later the same link is a new wish.
      outside.doubleTap = Duration.zero;
      await app.tap(find.text(S.setBot));
      expect(opened, hasLength(3));
    });

    testWidgets('an address goes on in the next line only when it fits in none, and then after a sign', (tester) async {
      final app = await open(tester);
      for (final (size, scale, whole) in const [(Size(360, 14000), 1.0, true), (Size(360, 14000), 1.15, true), (Size(320, 14000), 1.15, true), (Size(320, 28000), 1.6, false)]) {
        await app.show(const PrivacyPage(), size: size, textScale: scale);
        final line = tester.renderObject<RenderParagraph>(find.descendant(of: find.textContaining('গোপনীয়তা নিয়ে যোগাযোগ:'), matching: find.byType(RichText)));
        final words = line.text.toPlainText();
        // The letters of the address, and how far down each one stands.
        final letters = [
          for (var i = words.indexOf('shahriar'); i < words.length; i++)
            for (final box in line.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1)))
              if (words[i] != '\u200B') (words[i], box.top),
        ];
        expect(letters.map((l) => l.$1).join(), 'shahriar.bmb@gmail.com');
        final ends = [
          for (var i = 1; i < letters.length; i++)
            if (letters[i].$2 > letters[i - 1].$2) letters[i - 1].$1,
        ];
        expect(ends, whole ? isEmpty : everyElement(isIn(const ['.', '@'])), reason: '$size, $scale');
        expect(ends.isEmpty, whole);
      }
    });

    testWidgets('a mail on a phone without a mail app: the address is copied', (tester) async {
      final app = await open(tester);
      outside.launcher = (_, _) async => false;
      await app.show(const ContactPage());
      await app.tap(find.textContaining('ইমেইল:'));
      expect(copied, ['shahriar.bmb@gmail.com']);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('the other language begins at the top, and has its own voice', (tester) async {
      final app = await open(tester);
      final semantics = tester.ensureSemantics();
      Locale? voice(String words) => tester.getSemantics(find.text(words)).getSemanticsData().locale;
      await app.show(const PrivacyPage());
      await tester.drag(page, const Offset(0, -900));
      await app.settle();
      expect(find.text('গোপনীয়তা নীতি (Privacy policy)'), findsNothing);
      await app.tap(find.text('English'));
      expect(voice('Privacy policy'), const Locale('en'));
      await app.tap(find.text('বাংলা'));
      expect(voice('গোপনীয়তা নীতি (Privacy policy)'), isNot(const Locale('en')));
      semantics.dispose();
    });

    testWidgets('a strong word is not the lightest when all text is bold', (tester) async {
      final app = await open(tester);
      for (final bold in [false, true]) {
        await app.show(const ContactPage(), bold: bold);
        final line = tester.widget<RichText>(find.descendant(of: find.textContaining('ইমেইল:'), matching: find.byType(RichText)));
        final weights = <FontWeight>[];
        line.text.visitChildren((span) {
          if (span is TextSpan && span.text != null) weights.add((line.text.style!.merge(span.style)).fontWeight!);
          return true;
        });
        expect(weights.first.value, bold ? greaterThanOrEqualTo(line.text.style!.fontWeight!.value) : FontWeight.w500.value);
      }
    });

    testWidgets('language and place are kept when the phone ends the app', (tester) async {
      final app = await open(tester);
      await app.show(null);
      app.go.privacy();
      await app.settle();
      await app.tap(find.text('English'));
      await tester.drag(page, const Offset(0, -1200));
      await app.settle();
      final before = texts(tester);
      await tester.restartAndRestore();
      await app.settle();
      expect(texts(tester), before);
      await app.tap(find.byTooltip('ফিরে যান'));
      expect(find.byType(Shell), findsOneWidget);
    });
  });

  group('the licences', () {
    setUp(() {
      LicenseRegistry.reset();
      forgetLicences();
      // What an earlier test has read belongs to that test's clock.
      rootBundle.clear();
    });

    const bsd =
        '                    THE LICENCE\n\nCopyright 2014 The Flutter Authors. All rights reserved.\n\n'
        'Redistribution and use in source and binary forms, with or without\nmodification, are permitted provided that:\n\n'
        '   * Redistributions of source code must retain the above copyright notice.';
    Stream<LicenseEntry> some() => Stream.fromIterable(const [
      LicenseEntryWithLineBreaks(['sqflite'], bsd),
      LicenseEntryWithLineBreaks(['flutter'], bsd),
      LicenseEntryWithLineBreaks(['flutter', 'Skia'], 'Another licence'),
      LicenseEntryWithLineBreaks(['flutter_local_notifications_platform_interface'], bsd),
    ]);

    /// Reading the fonts' files takes as long as it takes.
    Future<void> loaded(TestApp app) async {
      for (var i = 0; i < 20 && texts(app.tester).isEmpty; i++) {
        await app.settle();
      }
    }

    testWidgets('they fit every shape', (tester) async {
      LicenseRegistry.addLicense(some);
      addLicences();
      final app = await open(tester);
      await app.everyShape(const LicencesPage(), 'licences', then: () => loaded(app));
      await app.everyShape(const LicencePage(package: 'flutter'), 'licence', then: () => loaded(app));
      await app.show(const LicencePage(package: 'flutter_local_notifications_platform_interface'), size: const Size(320, 640), textScale: 2);
      await app.shot('licence_long');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a line shows that they are being read; then a list by name, and their texts', (tester) async {
      final ready = Completer<void>();
      LicenseRegistry.addLicense(() async* {
        await ready.future;
        yield* some();
      });
      addLicences();
      final app = await open(tester);
      await app.show(null, size: const Size(360, 1400));
      app.go.licences();
      await app.settle();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      ready.complete();
      await loaded(app);
      expect(texts(tester), [
        S.licNote,
        'AndroidX',
        'Anek Bangla',
        'desugar_jdk_libs',
        'flutter',
        '২টি লাইসেন্স',
        'flutter_local_notifications_platform_interface',
        'Gson',
        'Guava',
        'Kotlin',
        'kotlinx.coroutines',
        'Material Icons',
        'Noto Serif Bengali',
        'Protocol Buffers',
        'ReLinker',
        'Skia',
        'sqflite',
      ]);

      await app.tap(find.text('flutter'));
      expect(texts(tester), [
        'flutter',
        'THE LICENCE',
        'Copyright 2014 The Flutter Authors. All rights reserved.',
        'Redistribution and use in source and binary forms, with or without modification, are permitted provided that:',
        '* Redistributions of source code must retain the above copyright notice.',
        'Another licence',
      ]);
      expect(tester.widget<Text>(find.text('THE LICENCE')).textAlign, TextAlign.center);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(tester.getSemantics(find.text('THE LICENCE')).getSemanticsData().locale, const Locale('en'));
      semantics.dispose();

      // The page of one package can be opened again without the list.
      forgetLicences();
      await tester.restartAndRestore();
      await loaded(app);
      expect(find.text('Another licence'), findsOneWidget);
      await app.tap(find.byTooltip('ফিরে যান'));
      await loaded(app);
      await app.tap(find.text('Anek Bangla'));
      expect(find.textContaining('SIL Open Font License', findRichText: true), findsWidgets);
    });

    testWidgets('what Android brings has its own licence, to the last line', (tester) async {
      addLicences();
      final app = await open(tester);
      for (final (name, first, last) in const [
        ('AndroidX', 'Apache License', 'limitations under the License.'),
        ('Protocol Buffers', 'Copyright 2008 Google Inc.', 'covered by the above license.'),
        ('desugar_jdk_libs', 'The GNU General Public License (GPL)', 'delete this exception statement from your version.'),
      ]) {
        await app.show(LicencePage(package: name), size: whole);
        await loaded(app);
        final words = texts(tester);
        expect(words.first, name);
        expect(words[1], startsWith(first));
        expect(words.last, endsWith(last));
      }
    });

    testWidgets('when they can\'t be read, the reader can try again', (tester) async {
      LicenseRegistry.addLicense(() => Stream.error(const FormatException('broken')));
      final app = await open(tester);
      await app.show(const LicencesPage());
      expect(tester.takeException(), isFormatException);
      expect(find.text(S.errPart), findsOneWidget);
      LicenseRegistry.reset();
      LicenseRegistry.addLicense(some);
      await app.tap(find.text(S.btnRetry));
      expect(find.text('sqflite'), findsOneWidget);
    });
  });

  group('the developer', () {
    /// Every address, as given on shahriarahmed.net.
    const addresses = [
      ('ORCID', 'orcid.org/0009-0005-3432-7559', 'https://orcid.org/0009-0005-3432-7559', _browser),
      ('Google Scholar', 'scholar.google.com', 'https://scholar.google.com/citations?user=Z7z7L_kAAAAJ', _browser),
      ('ইমেইল', 'shahriar.bmb@gmail.com', 'mailto:shahriar.bmb@gmail.com', _ownApp),
      ('ওয়েবসাইট', 'shahriarahmed.net', 'https://shahriarahmed.net', _browser),
      ('টেলিগ্রাম', 't.me/igfrostt', 'https://t.me/igfrostt', _ownApp),
      ('ফেসবুক', 'facebook.com/ig.frostt', 'https://www.facebook.com/ig.frostt', _ownApp),
      ('ইনস্টাগ্রাম', 'instagram.com/ig.frostt', 'https://www.instagram.com/ig.frostt', _ownApp),
      ('এক্স', 'x.com/0x_nation', 'https://x.com/0x_nation', _ownApp),
      ('লিংকডইন', 'linkedin.com/in/shahriar-bmb', 'https://www.linkedin.com/in/shahriar-bmb/', _ownApp),
      ('গিটহাব', 'github.com/fr-ost', 'https://github.com/fr-ost', _ownApp),
      ('Unique Labs', 'uniquelabs.org', 'https://www.uniquelabs.org', _browser),
    ];

    testWidgets('the page fits every shape', (tester) async {
      final app = await open(tester);
      await app.everyShape(const DeveloperPage(), 'developer');
      for (final scale in [1.0, 1.3, 1.6, 2.0]) {
        await app.show(const DeveloperPage(), size: Size(320, whole.height), textScale: scale, bold: true);
        expect(tester.takeException(), isNull);
        expectLargeEnough(tester);
      }
      for (final dark in [false, true]) {
        await app.show(const DeveloperPage(), size: const Size(360, 2020), dark: dark);
        await app.shot('developer_whole${dark ? '_dark' : ''}');
      }
    });

    testWidgets('it tells the facts, and no others', (tester) async {
      final app = await open(tester);
      final semantics = tester.ensureSemantics();
      await app.show(const DeveloperPage(), size: whole);
      expect(texts(tester), [
        'Shahriar Ahmed',
        'সহপ্রতিষ্ঠাতা ও সিওও, Unique Labs',
        'রাজশাহী, বাংলাদেশ',
        'Shahriar Ahmed ২০১৯ সালে সহপ্রতিষ্ঠাতা হিসেবে Unique Labs গড়ে তোলেন; তিনি প্রতিষ্ঠানটির সিওও এবং এর নয়টি ক্রোম এক্সটেনশনের সব কটির ডেভেলপার। এই অ্যাপ ও টেলিগ্রাম বট @BCSNWZ_bot তাঁর তৈরি।',
        'তিনি রাজশাহী বিশ্ববিদ্যালয়ে বায়োকেমিস্ট্রি ও মলিকুলার বায়োলজির গবেষক। বিএসসি (সম্মান) করেছেন ২০২১–২০২৬ সালে; এখন ক্যানসার বায়োলজিতে মাস্টার্স করছেন।',
        ...['৯', 'ক্রোম এক্সটেনশন', 'Unique Labs-এর সব কটি'],
        ...['UnfollowX Pro', 'GrowX', 'Unique PDF', 'FrameShot', 'Twofold', 'Rowlio', 'ScoreX', 'XAICG', 'UniqueFarm', 'uniquelabs.org'],
        ...['গবেষণাপত্র', 'সহলেখক'],
        'Solvent-dependent nonlinear optical response and potential Mcl-1 antagonist activity of an azo–hydrazone derivative: Experimental and theoretical studies',
        'Journal of Molecular Structure · ১৭ এপ্রিল ২০২৬',
        for (final (label, words, _, _) in addresses.take(2)) ...[label, words],
        ...['যোগাযোগ', 'ভাষা: বাংলা ও ইংরেজি'],
        for (final (label, words, _, _) in addresses.skip(2).take(3)) ...[label, words],
        ...['হোয়াটসঅ্যাপ', 'ig.frostt'],
        for (final (label, words, _, _) in addresses.skip(5)) ...[label, words],
        S.devCopyHint,
      ]);
      expect(find.bySemanticsLabel('Shahriar Ahmed-এর ছবি'), findsOneWidget);
      expect(tester.getSize(find.byType(Image)).width, 320);
      SemanticsFlags of(String words) => tester.getSemantics(find.text(words)).flagsCollection;
      expect(of('Shahriar Ahmed').isHeader, isTrue);
      expect(of('facebook.com/ig.frostt').isLink, isTrue);
      expect(tester.getSemantics(find.text('facebook.com/ig.frostt')).label, 'ফেসবুক\nfacebook.com/ig.frostt');
      semantics.dispose();
    });

    testWidgets('a tap opens an address, a long press copies it', (tester) async {
      final app = await open(tester);
      await app.show(const DeveloperPage(), size: whole);
      for (final (label, _, address, mode) in addresses) {
        await app.tap(find.text(label));
        expect(opened.last, (address, mode), reason: label);
      }
      expect(copied, isEmpty);
      final count = opened.length;
      for (final (label, _, address, _) in addresses) {
        await tester.longPress(find.text(label));
        await app.settle();
        expect(copied.last, address.replaceFirst('mailto:', ''), reason: label);
        expect(find.text(S.toastCopied), findsOneWidget);
      }
      expect(opened, hasLength(count));

      // WhatsApp has only a name to look up: any press copies it.
      copied.clear();
      await app.tap(find.text('ig.frostt'));
      await tester.longPress(find.text('ig.frostt'));
      await app.settle();
      expect(copied, ['ig.frostt', 'ig.frostt']);
      expect(opened, hasLength(count));

      // The page leads nowhere else.
      opened.clear();
      await tester.pump(const Duration(seconds: 5));
      for (var i = 0; i < pressable().evaluate().length; i++) {
        await app.tap(pressable().at(i));
      }
      expect({for (final (address, _) in opened) address}, {for (final (_, _, address, _) in addresses) address});
    });
  });
}
