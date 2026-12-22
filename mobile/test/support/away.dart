import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';

/// The app goes to the back, [change] happens in the phone's settings, and the
/// app comes to the front again.
Future<void> away(TestApp app, [void Function()? change]) async {
  Future<void> turn(AppLifecycleState to) => app.tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/lifecycle', const StringCodec().encodeMessage('$to'), (_) {});
  await turn(AppLifecycleState.paused);
  change?.call();
  await turn(AppLifecycleState.resumed);
  await app.settle();
}
