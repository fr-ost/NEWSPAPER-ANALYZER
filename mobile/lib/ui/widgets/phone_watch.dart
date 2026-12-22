import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/device.dart';
import '../../services/notices.dart';

/// What the phone lets the app do: the morning's and the evening's notice, an
/// alarm to the minute, and how it saves its battery.
typedef Phone = ({bool morning, bool evening, bool punctual, PhoneState device});

/// For a page that shows what the phone allows. Only the phone knows that, so
/// it is asked when the page opens, when the reader comes back from the
/// phone's settings, and after every question put here.
mixin PhoneWatch<T extends StatefulWidget> on State<T> {
  /// Null until the phone has answered, or if it can't.
  Phone? phone;

  /// The first answer is there, or won't come: the page can be shown. That
  /// takes a moment, in which it would have to guess.
  bool asked = false;

  late final AppLifecycleListener _life;
  int _turn = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: () => unawaited(_look()));
    unawaited(_look());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final notices = context.read<Notices>(), turn = ++_turn;
    Phone? now;
    try {
      now = (morning: await notices.allowed(), evening: await notices.eveningAllowed(), punctual: await notices.punctual(), device: await Device.state());
    } on Exception {
      // What was true a moment ago is the best guess.
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      phone = now ?? phone;
      asked = true;
    });
  }

  /// Opens a question or a page of the phone's, one at a time: a second tap
  /// would open the next one behind it.
  Future<void> ask(Future<void> Function() open) async {
    if (_busy) return;
    _busy = true;
    try {
      await open();
    } on Exception {
      // Nothing has changed then.
    } finally {
      _busy = false;
    }
    if (mounted) await _look();
  }
}
