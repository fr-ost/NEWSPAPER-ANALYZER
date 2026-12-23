/// Keeps the notices and the background checks in step with what the reader
/// has read, done and chosen.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../core/bn.dart';
import '../data/library.dart';
import '../data/settings.dart';
import '../domain/quiz.dart';
import 'background.dart';
import 'notices.dart';

class Reminders {
  Reminders({required this._settings, required this._library, required this.notices});

  final Settings _settings;
  final Library _library;
  final Notices notices;

  /// What the notices depend on. They are set again only when it changes.
  (bool, bool, int, String?, bool, bool)? _last;
  Future<void> _work = Future.value();

  /// Once, after the first page is on the screen. [open] is told of every
  /// tap on a notice, including the one that started the app.
  Future<void> start(void Function(Tap tap) open) => _then(() async {
    await notices.init(open);
    await Workmanager().initialize(backgroundMain);
    _settings.addListener(_changed);
    _library.addListener(_changed);
    await _refresh(again: true);
  });

  /// When the app comes to the front: the phone drops alarms after a forced
  /// stop, and the reader may have changed what it allows.
  Future<void> resume() => _then(() async {
    // The check in the background may have noted an edition.
    await _settings.reload();
    await _refresh(again: true);
  });

  void _changed() => unawaited(_then(_refresh));

  /// One after the other, and never in the way of the app.
  Future<void> _then(Future<void> Function() step) => _work = _work.then((_) => step()).catchError((Object _) {});

  Future<void> _refresh({bool again = false}) async {
    final today = isoDay(_library.today);
    final latest = _library.latest;
    final here = latest?.key == today ? latest : null;
    final quiz = here == null ? null : Quiz.daily(here);
    final done = here != null && (quiz == null || _library.isDone(quiz));
    // Past midnight the evening that has gone is over: only its notice goes.
    final skip = done && _library.today == _library.date;
    final now = (_settings.dailyNotice, _settings.eveningNotice, _settings.eveningHour, here?.key, done, skip);
    if (now == _last && !again) return;
    _last = now;
    if (again) await planChecks(_settings, clock: () => _library.now);
    if (here == null) {
      await notices.armMorning();
    } else if (_isAway) {
      // The reader has looked in and left before it came. The check in the
      // background would find it here and say nothing.
      await notices.announce(here);
    } else {
      await notices.seen(today);
    }
    if (done) await notices.quizDone();
    await notices.armEvening(skipToday: skip);
  }

  static bool get _isAway => switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.hidden || AppLifecycleState.paused => true,
    _ => false,
  };

  void dispose() {
    _settings.removeListener(_changed);
    _library.removeListener(_changed);
  }
}
