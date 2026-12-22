import 'package:bcs_daily_news/services/background.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmanager/workmanager.dart';

/// Android's side of the notices, and what it was asked for, in order:
/// 'zonedSchedule:0', 'show:0', 'cancel:100' and so on.
class FakePhone {
  static const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

  final calls = <String>[];
  final _args = <String, Map<Object?, Object?>>{};
  bool exact = false;

  /// The alarms that are still to ring.
  final waiting = <int>{};

  /// The background work planned.
  FakeWork work = FakeWork();

  /// The notice that started the app, if one did.
  String? launchedBy;

  /// Also makes [work] the phone's list of background work.
  void plugIn() {
    // The class puts one for this computer in, the first time it is used.
    Workmanager();
    WorkmanagerPlatform.instance = work = FakeWork();
    waiting.clear();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) async {
      switch (c.method) {
        case 'canScheduleExactNotifications':
          return exact;
        case 'initialize' || 'createNotificationChannel':
          return true;
        case 'pendingNotificationRequests':
          return [
            for (final id in waiting) {'id': id},
          ];
        case 'getNotificationAppLaunchDetails':
          return {
            'notificationLaunchedApp': launchedBy != null,
            if (launchedBy != null) 'notificationResponse': {'notificationId': 0, 'notificationResponseType': 0, 'payload': launchedBy},
          };
      }
      final a = c.arguments is Map ? c.arguments as Map<Object?, Object?> : <Object?, Object?>{};
      if (c.method == 'zonedSchedule') waiting.add(a['id']! as int);
      if (c.method == 'cancel') waiting.remove(a['id']);
      calls.add('${c.method}:${a['id']}');
      _args['${c.method}:${a['id']}'] = a;
      return null;
    });
  }

  /// The reader taps a notice while the app is running.
  Future<void> tap(String payload) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('didReceiveNotificationResponse', {'notificationId': 0, 'notificationResponseType': 0, 'payload': payload})),
    (_) {},
  );

  void unplug() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  }

  Map<Object?, Object?> last(String call) => _args[call]!;

  /// '2026-12-23T08:05, every day' or '…, once'.
  String alarm(int id) {
    final a = last('zonedSchedule:$id');
    return '${(a['scheduledDateTime']! as String).substring(0, 16)}, ${a['matchDateTimeComponents'] == null ? 'once' : 'every day'}';
  }

  Map<Object?, Object?> how(String call) => last(call)['platformSpecifics']! as Map<Object?, Object?>;
}

/// Android's list of background work.
class FakeWork extends WorkmanagerPlatform {
  final planned = <String, Duration>{};

  @override
  Future<void> initialize(Function callbackDispatcher, {bool isInDebugMode = false}) async => expect(callbackDispatcher, same(backgroundMain));

  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    OutOfQuotaPolicy? outOfQuotaPolicy,
    ForegroundServiceConfig? foregroundServiceConfig,
    bool expedited = false,
  }) async {
    // Android refuses work that is both delayed and expedited.
    expect(expedited, isFalse);
    expect(existingWorkPolicy, ExistingWorkPolicy.keep);
    expect(uniqueName, 'edition-${inputData!['key']}');
    planned.putIfAbsent(uniqueName, () => initialDelay!);
  }
}
