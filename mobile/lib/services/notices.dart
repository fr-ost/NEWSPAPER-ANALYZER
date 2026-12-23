/// The morning notification and the evening reminder.
///
/// The morning has one notice from two sources: an alarm the phone keeps by
/// itself, and the background check (background.dart), which puts the day's
/// headline in its place. Both use the same tag and id, so that the reader
/// never sees two.
library;

import 'dart:ui' show Color;

import 'package:clock/clock.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/bn.dart';
import '../core/strings.dart';
import '../data/models.dart';
import '../data/settings.dart';
import 'device.dart';

/// UTC+6 all year, so that no time zone database is needed.
final _dhaka = tz.Location('Asia/Dhaka', [tz.minTime], [0], [const tz.TimeZone(dhakaOffset, isDst: false, abbreviation: '+06')]);

/// What a tap on a notice asks for. Anything can arrive here, since other
/// apps may start this one with a payload of their own.
sealed class Tap {
  const Tap();

  static const _edition = 'edition:';

  factory Tap.of(String? payload) => switch (payload) {
    'quiz' => const QuizTap(),
    final p? when p.startsWith(_edition) && isEditionKey(p.substring(_edition.length)) => EditionTap(p.substring(_edition.length)),
    _ => const TodayTap(),
  };
}

class TodayTap extends Tap {
  const TodayTap();
}

/// The day's questions.
class QuizTap extends Tap {
  const QuizTap();
}

class EditionTap extends Tap {
  const EditionTap(this.key);
  final String key;
}

class Notices {
  Notices(this._settings, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final Settings _settings;
  final DateTime Function() _clock;
  final _plugin = FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// The same id, tag and channel as in the engine's app/push.py.
  static const morningId = 0;
  static const morningTag = 'bcs-briefing';
  static const _morning = AndroidNotificationChannel('daily_briefing', S.notifChDaily, description: S.notifChDailyDesc, importance: Importance.high);

  static const eveningId = 100;
  static const eveningTag = 'bcs-quiz';
  static const _evening = AndroidNotificationChannel('quiz_reminder', S.notifChEvening, description: S.notifChEveningDesc);

  /// The editions come out from 8:00:09 on, most within a minute.
  static const morningMinutes = 8 * 60 + 5;

  static const _icon = 'ic_stat_paper';

  /// The paper's green; Android lightens it by itself where it is dark.
  static const _colour = Color(0xFF00694A);

  /// Once, when the app starts. [open] is told of every tap on a notice,
  /// including the one that started the app.
  Future<void> init(void Function(Tap tap) open) async {
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings(_icon)),
      onDidReceiveNotificationResponse: (r) => open(Tap.of(r.payload)),
    );
    await _android?.createNotificationChannel(_morning);
    await _android?.createNotificationChannel(_evening);
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) open(Tap.of(launch!.notificationResponse?.payload));
  }

  /// Sets the morning alarm as things stand. At every start and return, after
  /// a change in the settings, and after the notice has been taken away.
  Future<void> armMorning() async {
    if (!_settings.dailyNotice) return _plugin.cancel(id: morningId, tag: morningTag);
    final today = isoDay(toDhaka(_clock()));
    await _arm(id: morningId, minutes: morningMinutes, skipToday: _reached(today), title: S.notifLocalTitle, body: S.notifLocalBody, payload: 'today', details: _morningDetails(replaces: false));
  }

  int get eveningHour => _settings.eveningHour;

  /// The evening alarm is still to ring.
  Future<bool> eveningWaits() async => (await _plugin.pendingNotificationRequests()).any((n) => n.id == eveningId);

  /// Sets the evening alarm. [skipToday] when the day's questions are done,
  /// or the day has none.
  Future<void> armEvening({required bool skipToday}) async {
    if (!_settings.eveningNotice) return _plugin.cancel(id: eveningId, tag: eveningTag);
    await _arm(
      id: eveningId,
      minutes: _settings.eveningHour * 60,
      skipToday: skipToday,
      title: S.notifEveningTitle,
      body: S.notifEveningBody,
      payload: 'quiz',
      details: NotificationDetails(
        android: AndroidNotificationDetails(
          _evening.id,
          _evening.name,
          channelDescription: _evening.description,
          icon: _icon,
          color: _colour,
          tag: eveningTag,
          timeoutAfter: const Duration(hours: 6).inMilliseconds,
        ),
      ),
    );
  }

  /// [edition] has come while the app is closed or put away: its headline
  /// takes the place of the alarm's text, without a second sound if that is
  /// still showing.
  Future<void> announce(Edition edition) async {
    // The app and the check in the background each have a copy of the note.
    await _settings.reload();
    if (_reached(edition.key)) return;
    await _settings.setNotified(edition.key);
    if (!_settings.dailyNotice) return;
    // First, so that an alarm of today that is late doesn't ring any more.
    await armMorning();
    final body = headlineOf(edition);
    await _plugin.show(
      id: morningId,
      title: S.notifTitle(bnDayMonth(edition.date)),
      body: body,
      notificationDetails: _morningDetails(replaces: true, long: body),
      payload: 'edition:${edition.key}',
    );
  }

  /// The reader has the edition [key] before them: no notice of it any more.
  Future<void> seen(String key) async {
    if (!_reached(key)) await _settings.setNotified(key);
    // This takes the alarm along with the notice.
    await _plugin.cancel(id: morningId, tag: morningTag);
    await armMorning();
  }

  /// The day's questions are done: the evening's notice goes, if it is there,
  /// and its alarm with it.
  Future<void> quizDone() => _plugin.cancel(id: eveningId, tag: eveningTag);

  /// The edition [key], or a later one, was announced or seen already.
  bool _reached(String key) => (_settings.notified ?? '').compareTo(key) >= 0;

  static String headlineOf(Edition e) => S.notifBody(e.stories.first.headline, e.stories.length, e.mcqs.length, weekly: e.weekly != null);

  NotificationDetails _morningDetails({required bool replaces, String? long}) => NotificationDetails(
    android: AndroidNotificationDetails(
      _morning.id,
      _morning.name,
      channelDescription: _morning.description,
      icon: _icon,
      color: _colour,
      tag: morningTag,
      importance: Importance.high,
      priority: Priority.high,
      onlyAlertOnce: replaces,
      // Gone before the next morning, so that that one rings again.
      timeoutAfter: const Duration(hours: 20).inMilliseconds,
      styleInformation: long == null ? null : BigTextStyleInformation(long),
    ),
  );

  /// A repeating alarm always takes the next time of day from now on, whatever
  /// date it is given. To leave today out, tomorrow's is set alone; the next
  /// start or check makes it a repeating one again.
  Future<void> _arm({
    required int id,
    required int minutes,
    required bool skipToday,
    required String title,
    required String body,
    required String payload,
    required NotificationDetails details,
  }) async {
    final now = tz.TZDateTime.from(_clock(), _dhaka);
    final today = tz.TZDateTime(_dhaka, now.year, now.month, now.day, 0, minutes);
    final due = now.isBefore(today);
    // To the minute where the phone allows it, else within about an hour.
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    // The plugin refuses a time that is past by its own clock: it gets this one.
    await withClock(
      Clock(_clock),
      () => _plugin.zonedSchedule(
        id: id,
        scheduledDate: due && !skipToday ? today : tz.TZDateTime(_dhaka, now.year, now.month, now.day + 1, 0, minutes),
        notificationDetails: details,
        androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
        payload: payload,
        matchDateTimeComponents: due && skipToday ? null : DateTimeComponents.time,
      ),
    );
  }

  // ---- What the phone allows

  /// The phone lets the morning's notice through.
  Future<bool> allowed() => _passes(_morning);

  /// The same for the evening's: the phone lets the reader turn off either.
  Future<bool> eveningAllowed() => _passes(_evening);

  Future<bool> _passes(AndroidNotificationChannel channel) async {
    if (!(await _android?.areNotificationsEnabled() ?? false)) return false;
    final channels = await _android?.getNotificationChannels() ?? const [];
    return !channels.any((c) => c.id == channel.id && c.importance == Importance.none);
  }

  /// The phone's own question, once; after that its settings page, which works
  /// on every version and also after a "no". Only Android 13 and newer have
  /// the question, and only while all of the app's notices are off.
  Future<void> allow() async {
    // A slow phone's word came too late for the page that asks, or the reader
    // has seen to it meanwhile.
    if (await allowed()) return;
    if (_settings.noticeAsked || (await Device.state()).sdk < 33 || (await _android?.areNotificationsEnabled() ?? false)) {
      await _android?.openAppNotificationSettings();
    } else {
      await _settings.setNoticeAsked();
      await _android?.requestNotificationsPermission();
    }
  }

  /// The alarm may ring to the minute.
  Future<bool> punctual() async => await _android?.canScheduleExactNotifications() ?? false;

  /// The phone's page on which the reader allows that (Android 12 and newer).
  Future<void> askPunctual() async => _android?.requestExactAlarmsPermission();

  Future<void> openSettings() async => _android?.openAppNotificationSettings();
}
