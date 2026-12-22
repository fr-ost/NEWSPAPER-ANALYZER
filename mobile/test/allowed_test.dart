import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/services/notices.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications'), system = MethodChannel('bcs/system');

  // The phone: its version, whether it lets the app's notices through at all,
  // and which of the two kinds the reader has turned off there.
  late int sdk;
  late bool enabled;
  late Set<String> off;
  late List<String> opened;

  setUp(() {
    (sdk, enabled, off, opened) = (34, true, {}, []);
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    messenger
      ..setMockMethodCallHandler(system, (_) async => {'maker': 'google', 'sdk': sdk, 'free': false, 'restricted': false})
      ..setMockMethodCallHandler(plugin, (call) async {
        switch (call.method) {
          case 'areNotificationsEnabled':
            return enabled;
          case 'getNotificationChannels':
            return [
              for (final id in const ['daily_briefing', 'quiz_reminder'])
                {
                  'id': id, 'name': id, 'importance': off.contains(id) ? 0 : 4, 'showBadge': true, 'bypassDnd': false, //
                  'playSound': true, 'enableLights': false, 'enableVibration': true, 'ledColor': 0, 'audioAttributesUsage': 5,
                },
            ];
          case 'requestNotificationsPermission' || 'openAppNotificationSettings':
            opened.add(call.method);
        }
        return true;
      });
    addTearDown(
      () => messenger
        ..setMockMethodCallHandler(system, null)
        ..setMockMethodCallHandler(plugin, null),
    );
  });

  Future<Notices> notices([Map<String, Object> settings = const {}]) async {
    SharedPreferences.setMockInitialValues(settings);
    return Notices(await Settings.load());
  }

  test('each notice has its own switch in the phone', () async {
    final n = await notices();
    Future<(bool, bool)> both() async => (await n.allowed(), await n.eveningAllowed());
    expect(await both(), (true, true));
    off = {'daily_briefing'};
    expect(await both(), (false, true));
    off = {'quiz_reminder'};
    expect(await both(), (true, false));
    // And one above both.
    (off, enabled) = ({}, false);
    expect(await both(), (false, false));
  });

  test('the phone\'s own question comes once, then its settings', () async {
    final n = await notices();
    enabled = false;
    await n.allow();
    expect(opened, ['requestNotificationsPermission']);
    await n.allow();
    expect(opened, ['requestNotificationsPermission', 'openAppNotificationSettings']);
  });

  test('a phone without that question opens its settings at the first tap', () async {
    // Before Android 13.
    (sdk, enabled) = (31, false);
    await (await notices()).allow();
    expect(opened, ['openAppNotificationSettings']);
    // One kind alone is off: the question would change nothing.
    (sdk, enabled, off) = (34, true, {'daily_briefing'});
    await (await notices()).allow();
    expect(opened, ['openAppNotificationSettings', 'openAppNotificationSettings']);
  });

  test('nothing opens where the phone lets the notice through already', () async {
    // The welcome page asks too when a slow phone hasn't answered in time.
    for (sdk in const [24, 31, 33, 36]) {
      await (await notices()).allow();
      await (await notices({'noticeAsked': true})).allow();
      expect(opened, isEmpty, reason: 'API $sdk');
    }
  });
}
