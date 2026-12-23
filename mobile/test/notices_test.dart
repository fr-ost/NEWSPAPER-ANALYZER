import 'dart:convert';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/services/background.dart';
import 'package:bcs_daily_news/services/notices.dart';
import 'package:bcs_daily_news/services/reminders.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/data.dart';
import 'support/phone.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final phone = FakePhone();

  late Settings settings;
  late Store store;
  late FakeHost host;

  Future<void> prefer(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    settings = await Settings.load();
  }

  setUp(() async {
    phone
      ..calls.clear()
      ..exact = false
      ..launchedBy = null
      ..plugIn();
    store = await memoryStore();
    host = FakeHost('raw.example');
    await prefer({'eveningNotice': true});
  });
  tearDown(() async {
    phone.unplug();
    await store.close();
  });

  DateTime utc(String t) => DateTime.parse('${t}Z');
  Notices noticesAt(String t) => Notices(settings, clock: () => utc(t));

  group('a tap on a notice', () {
    test('opens what its payload names, and today otherwise', () {
      expect((Tap.of('edition:2026-12-22') as EditionTap).key, '2026-12-22');
      expect((Tap.of('edition:2026-12-22-m2') as EditionTap).key, '2026-12-22-m2');
      expect(Tap.of('quiz'), isA<QuizTap>());
      for (final p in [null, '', 'today', 'edition:', 'edition:../../etc', 'edition:2026-13-45', 'EDITION:2026-12-22', 'quiz ']) {
        expect(Tap.of(p), isA<TodayTap>(), reason: '$p');
      }
    });
  });

  group('the morning alarm', () {
    test('rings today while it is early, tomorrow after', () async {
      await noticesAt('2026-12-22T01:00:00').armMorning();
      expect(phone.alarm(0), '2026-12-22T08:05, every day');
      await noticesAt('2026-12-22T02:05:00').armMorning();
      expect(phone.alarm(0), '2026-12-23T08:05, every day');
      // Past midnight in Bangladesh, still the day before in UTC.
      await noticesAt('2026-12-31T19:00:00').armMorning();
      expect(phone.alarm(0), '2027-01-01T08:05, every day');
    });

    test('is in the time of Bangladesh wherever the phone is', () async {
      await noticesAt('2026-12-22T01:00:00').armMorning();
      expect(phone.last('zonedSchedule:0')['timeZoneName'], 'Asia/Dhaka');
    });

    test('leaves today out when its edition was seen, then goes on', () async {
      await settings.setNotified('2026-12-22');
      await noticesAt('2026-12-22T02:01:00').armMorning();
      expect(phone.alarm(0), '2026-12-23T08:05, once');
      await noticesAt('2026-12-23T01:00:00').armMorning();
      expect(phone.alarm(0), '2026-12-23T08:05, every day');
    });

    test('goes with its notice when it is switched off', () async {
      settings.dailyNotice = false;
      await noticesAt('2026-12-22T01:00:00').armMorning();
      expect(phone.calls, ['cancel:0']);
      expect(phone.last('cancel:0')['tag'], 'bcs-briefing');
    });

    test('rings to the minute only where the phone allows it', () async {
      await noticesAt('2026-12-22T01:00:00').armMorning();
      expect(phone.how('zonedSchedule:0')['scheduleMode'], 'inexactAllowWhileIdle');
      phone.exact = true;
      await noticesAt('2026-12-22T01:00:00').armMorning();
      expect(phone.how('zonedSchedule:0')['scheduleMode'], 'exactAllowWhileIdle');
    });

    test('says so aloud, on the engine\'s channel', () async {
      await noticesAt('2026-12-22T01:00:00').armMorning();
      final a = phone.last('zonedSchedule:0'), how = phone.how('zonedSchedule:0');
      expect((a['title'], a['body'], a['payload']), (S.notifLocalTitle, S.notifLocalBody, 'today'));
      expect((how['tag'], how['channelId'], how['icon'], how['onlyAlertOnce']), ('bcs-briefing', 'daily_briefing', 'ic_stat_paper', false));
      // It goes before the next one comes, or that one would be silent.
      expect(how['timeoutAfter'], lessThan(const Duration(hours: 24).inMilliseconds));
    });
  });

  test('every notice wears the paper\'s green', () async {
    final notices = noticesAt('2026-12-22T01:00:00');
    await notices.armMorning();
    await notices.armEvening(skipToday: false);
    await notices.announce(Edition.fromJson(seedEditions.first));
    for (final call in ['zonedSchedule:0', 'zonedSchedule:100', 'show:0']) {
      final how = phone.how(call);
      expect(Color.fromARGB(how['colorAlpha']! as int, how['colorRed']! as int, how['colorGreen']! as int, how['colorBlue']! as int), Palette.light.green, reason: call);
    }
  });

  group('the evening alarm', () {
    test('comes at the hour chosen, unless the day is done', () async {
      settings.eveningHour = 20;
      await noticesAt('2026-12-22T03:00:00').armEvening(skipToday: false);
      expect(phone.alarm(100), '2026-12-22T20:00, every day');
      await noticesAt('2026-12-22T03:00:00').armEvening(skipToday: true);
      expect(phone.alarm(100), '2026-12-23T20:00, once');
      await noticesAt('2026-12-22T15:00:00').armEvening(skipToday: false);
      expect(phone.alarm(100), '2026-12-23T20:00, every day');
      expect(phone.last('zonedSchedule:100')['payload'], 'quiz');
    });

    test('is off until it is wanted', () async {
      await prefer({});
      await noticesAt('2026-12-22T03:00:00').armEvening(skipToday: false);
      expect(phone.calls, ['cancel:100']);
    });
  });

  group('the background check', () {
    Future<bool> check(String key, String t) => checkEdition(key, store: store, client: clientOf([host]), notices: noticesAt(t), clock: () => utc(t));

    test('comes back later while the edition is not out', () async {
      expect(await check('2026-12-22', '2026-12-22T02:07:00'), isFalse);
      host.down = true;
      expect(await check('2026-12-22', '2026-12-22T02:22:00'), isFalse);
      expect(phone.calls, isEmpty);
      expect(settings.notified, isNull);
    });

    test('puts the headline in the place of the alarm, once', () async {
      host.publish(seedTexts, '2026-12-22T02:00:40Z');
      expect(await check('2026-12-22', '2026-12-22T02:09:00'), isTrue);
      // The alarm first: one that is late mustn't ring over the headline.
      expect(phone.calls, ['zonedSchedule:0', 'show:0', 'zonedSchedule:100']);
      expect(phone.alarm(0), '2026-12-23T08:05, every day');
      expect(phone.alarm(100), '2026-12-22T21:00, every day');

      final e = seedEditions.first, shown = phone.last('show:0'), how = phone.how('show:0');
      expect(shown['title'], S.notifTitle(bnDayMonth(DateTime.utc(2026, 12, 22))));
      expect(shown['body'], startsWith(((e['stories']! as List).first as Map)['headline'] as String));
      expect(shown['payload'], 'edition:2026-12-22');
      expect((how['tag'], how['channelId'], how['onlyAlertOnce']), ('bcs-briefing', 'daily_briefing', true));
      expect((await store.edition('2026-12-22'))!.stories, hasLength((e['stories']! as List).length));

      phone.calls.clear();
      expect(await check('2026-12-22', '2026-12-22T02:24:00'), isTrue);
      expect(phone.calls, isEmpty);
    });

    test('says nothing when the reader has the edition already', () async {
      await fill(store);
      expect(await check('2026-12-22', '2026-12-22T02:09:00'), isTrue);
      expect(phone.calls, isEmpty);
      expect(host.asked, isEmpty);
    });

    test('fetches the edition but keeps quiet when the notice is off', () async {
      settings.dailyNotice = false;
      host.publish(seedTexts, '2026-12-22T02:00:40Z');
      expect(await check('2026-12-22', '2026-12-22T02:09:00'), isTrue);
      expect(phone.calls, ['zonedSchedule:100']);
      expect(await store.edition('2026-12-22'), isNotNull);
    });

    test('drops the evening of a day without questions', () async {
      final d = jsonDecode(seedTexts.first) as Map;
      host.publish([
        jsonEncode({...d, 'mcqs': <Object>[]}),
      ], '2026-12-22T02:00:40Z');
      expect(await check('2026-12-22', '2026-12-22T02:09:00'), isTrue);
      expect(phone.alarm(100), '2026-12-23T21:00, once');
      expect(phone.last('show:0')['body'], endsWith('টি খবর'));
    });

    test('ends at four in the afternoon and with its day', () async {
      expect(await check('2026-12-22', '2026-12-22T09:59:00'), isFalse);
      // The next day's own check is about to run, and its alarm may be late.
      expect(await check('2026-12-22', '2026-12-23T02:10:00'), isTrue);
      expect(phone.calls, isEmpty);
      expect(await check('2026-12-22', '2026-12-22T10:00:00'), isTrue);
      expect(host.asked, everyElement('editions/2026-12-22.json'));
    });

    test('keeps the alarms going on a phone that is online only later', () async {
      // The 22nd is seen and done: both alarms are set for the 23rd, once.
      await settings.setNotified('2026-12-22');
      Future<void> once() async {
        await noticesAt('2026-12-22T02:02:00').armMorning();
        await noticesAt('2026-12-22T04:00:00').armEvening(skipToday: true);
        expect((phone.alarm(0), phone.alarm(100)), ('2026-12-23T08:05, once', '2026-12-23T21:00, once'));
      }

      await once();
      expect(await check('2026-12-23', '2026-12-23T12:00:00'), isTrue);
      expect((phone.alarm(0), phone.alarm(100)), ('2026-12-24T08:05, every day', '2026-12-23T21:00, every day'));
      // Or only in the night after.
      await once();
      expect(await check('2026-12-23', '2026-12-23T22:00:00'), isTrue);
      expect((phone.alarm(0), phone.alarm(100)), ('2026-12-24T08:05, every day', '2026-12-24T21:00, every day'));
      // The app was open in the meantime and has seen to them.
      await fill(store);
      phone.calls.clear();
      expect(await check('2026-12-21', '2026-12-22T11:00:00'), isTrue);
      expect(phone.calls, isEmpty);
    });

    test('leaves the evening\'s alarm alone in its own hour', () async {
      // Set for this day only, and not to the minute: it may ring until ten.
      await noticesAt('2026-12-21T04:00:00').armEvening(skipToday: true);
      expect(phone.alarm(100), '2026-12-22T21:00, once');
      expect(await check('2026-12-22', '2026-12-22T15:11:00'), isTrue);
      expect(phone.alarm(100), '2026-12-22T21:00, once');
      // It has rung.
      phone.waiting.remove(100);
      expect(await check('2026-12-22', '2026-12-22T15:41:00'), isTrue);
      expect(phone.alarm(100), '2026-12-23T21:00, every day');
    });
  });

  group('the checks planned', () {
    List<String> keys(String dhaka, String notified) => [for (final (key, _) in dueChecks(DateTime.parse('${dhaka}Z'), notified)) key];

    test('are the next three mornings, a few minutes past eight', () {
      expect(keys('2026-12-31T07:00:00', '2026-12-30'), ['2026-12-31', '2027-01-01', '2027-01-02']);
      final seen = <int>{};
      for (var i = 0; i < 300; i++) {
        final all = dueChecks(DateTime.utc(2026, 12, 31, 7), '');
        for (final (n, (_, wait)) in all.indexed) {
          expect(wait.inSeconds, inInclusiveRange((n * 24 + 1) * 3600 + 360, (n * 24 + 1) * 3600 + 360 + 540));
          seen.add(wait.inSeconds % 3600);
        }
      }
      // Not every phone at the same second.
      expect(seen.length, greaterThan(200));
    });

    test('leave out a day that was announced or is over', () {
      expect(keys('2026-12-31T09:00:00', '2026-12-31'), ['2027-01-01', '2027-01-02']);
      expect(keys('2026-12-31T16:00:00', ''), ['2027-01-01', '2027-01-02']);
      expect(dueChecks(DateTime.utc(2026, 12, 31, 10), '').first, ('2026-12-31', const Duration(minutes: 15)));
    });

    test('are handed to the phone once each', () async {
      await planChecks(settings, clock: () => utc('2026-12-22T01:00:00'));
      final before = {...phone.work.planned};
      await planChecks(settings, clock: () => utc('2026-12-22T01:30:00'));
      expect(phone.work.planned.keys, ['edition-2026-12-22', 'edition-2026-12-23', 'edition-2026-12-24']);
      expect(phone.work.planned, before);
    });
  });

  group('what the reader does', () {
    late DateTime now;
    late Library library;
    late Reminders reminders;
    final taps = <Tap>[];

    Future<void> open(String t, {int without = 0}) async {
      now = utc(t);
      await fill(store, without: without);
      library = Library(store, clock: () => now);
      await library.load();
      taps.clear();
      reminders = Reminders(
        settings: settings,
        library: library,
        notices: Notices(settings, clock: () => now),
      );
      await reminders.start(taps.add);
    }

    tearDown(() => reminders.dispose());

    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

    test('nothing yet: the alarms wait, the checks are planned', () async {
      await open('2026-12-22T01:00:00', without: 1);
      expect(phone.alarm(0), '2026-12-22T08:05, every day');
      expect(phone.alarm(100), '2026-12-22T21:00, every day');
      expect(phone.work.planned, hasLength(3));
      expect(taps, isEmpty);
    });

    test('the edition is on the screen: its notice goes, the next is tomorrow', () async {
      await open('2026-12-22T02:01:00');
      expect(phone.calls, containsAllInOrder(['cancel:0', 'zonedSchedule:0']));
      expect(phone.alarm(0), '2026-12-23T08:05, once');
      expect(settings.notified, '2026-12-22');
    });

    group('the reader has looked in and left before the edition came:', () {
      final binding = TestWidgetsFlutterBinding.instance;

      Future<void> leave() async {
        await open('2026-12-22T02:03:00', without: 1);
        expect(phone.alarm(0), '2026-12-22T08:05, every day');
        for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
          binding.handleAppLifecycleStateChanged(s);
        }
        phone.calls.clear();
      }

      Future<void> comes() async {
        await fill(store);
        await library.wake();
        await settle();
        expect(library.latest!.key, '2026-12-22');
      }

      tearDown(() => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));

      test('it is announced', () async {
        await leave();
        await comes();
        expect(phone.calls.where((c) => c.startsWith('show')), ['show:0']);
        expect(phone.last('show:0')['payload'], 'edition:2026-12-22');
        expect(phone.alarm(0), '2026-12-23T08:05, once');
        // The check in the background has nothing left to say.
        phone.calls.clear();
        expect(await checkEdition('2026-12-22', store: store, client: clientOf([host]), notices: noticesAt('2026-12-22T02:09:00'), clock: () => utc('2026-12-22T02:09:00')), isTrue);
        expect(phone.calls, isEmpty);
        // The reader is back: the notice goes.
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await reminders.resume();
        expect(phone.calls, contains('cancel:0'));
        expect(phone.calls, isNot(contains('show:0')));
      });

      test('not if the check in the background has just said it', () async {
        await leave();
        // That one writes into the same file, in an engine of its own.
        SharedPreferences.setMockInitialValues({'eveningNotice': true, 'notified': '2026-12-22'});
        await comes();
        expect(phone.calls, isNot(contains('show:0')));
      });
    });

    test('the questions are answered: no reminder this evening', () async {
      await open('2026-12-22T03:00:00');
      expect(phone.alarm(100), '2026-12-22T21:00, every day');
      phone.calls.clear();
      final quiz = Quiz.daily((await library.edition('2026-12-22'))!)!;
      for (final q in quiz.questions) {
        await library.answer(quiz, q, 0);
      }
      await settle();
      expect(phone.calls, containsAllInOrder(['cancel:100', 'zonedSchedule:100']));
      expect(phone.alarm(100), '2026-12-23T21:00, once');
    });

    test('the choices in the settings take effect at once', () async {
      await open('2026-12-22T03:00:00');
      settings.eveningHour = 19;
      await settle();
      expect(phone.alarm(100), '2026-12-22T19:00, every day');
      phone.calls.clear();
      settings
        ..eveningNotice = false
        ..dailyNotice = false;
      await settle();
      expect(phone.calls.toSet(), {'cancel:0', 'cancel:100'});
      expect(phone.calls.last, 'cancel:100');
    });

    test('other settings leave the alarms alone', () async {
      await open('2026-12-22T03:00:00');
      phone.calls.clear();
      settings.textSize = 1.3;
      await settle();
      expect(phone.calls, isEmpty);
      // A return to the app sets them again: a forced stop drops them.
      await reminders.resume();
      expect(phone.calls, contains('zonedSchedule:0'));
    });

    test('a tap that started the app is passed on', () async {
      phone.launchedBy = 'edition:2026-12-22';
      await open('2026-12-22T03:00:00');
      expect((taps.single as EditionTap).key, '2026-12-22');
    });
  });
}
