import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The reader's choices, kept in the phone's preferences.
class Settings extends ChangeNotifier {
  Settings(this._prefs);

  final SharedPreferences _prefs;

  static Future<Settings> load() async => Settings(await SharedPreferences.getInstance());

  /// Text sizes on offer, times the phone's own setting.
  static const textSizes = [0.9, 1.0, 1.15, 1.3, 1.5];

  ThemeMode get themeMode => ThemeMode.values.asNameMap()[_prefs.getString('theme')] ?? ThemeMode.system;
  set themeMode(ThemeMode v) => _set('theme', v.name);

  double get textSize {
    final v = _prefs.getDouble('textSize') ?? 1.0;
    return textSizes.contains(v) ? v : 1.0;
  }

  set textSize(double v) => _set('textSize', v);

  /// The morning notification. On from the start; it still needs the phone's
  /// permission.
  bool get dailyNotice => _prefs.getBool('dailyNotice') ?? true;
  set dailyNotice(bool v) => _set('dailyNotice', v);

  /// The evening reminder, for a day whose quiz is still open.
  bool get eveningNotice => _prefs.getBool('eveningNotice') ?? false;
  set eveningNotice(bool v) => _set('eveningNotice', v);

  /// The hours on offer for the evening reminder.
  static const eveningHours = [19, 20, 21, 22, 23];

  /// The hour in Dhaka at which the evening reminder comes.
  int get eveningHour {
    final v = _prefs.getInt('eveningHour') ?? 21;
    return eveningHours.contains(v) ? v : 21;
  }

  set eveningHour(int v) => _set('eveningHour', v);

  /// The part for the written test is kept open on every story.
  bool get writtenOpen => _prefs.getBool('writtenOpen') ?? false;
  set writtenOpen(bool v) => _set('writtenOpen', v);

  /// The hint above a quiz's options has done its work.
  bool get quizKnown => _prefs.getBool('quizKnown') ?? false;
  set quizKnown(bool v) => _set('quizKnown', v);

  /// The line on the Today page about notifications being off was closed.
  bool get noticeHintClosed => _prefs.getBool('noticeHintClosed') ?? false;
  set noticeHintClosed(bool v) => _set('noticeHintClosed', v);

  /// The phone's own question about notifications has been put on this phone.
  /// It is put once; after that only the phone's settings help.
  bool get noticeAsked => _prefs.getBool('noticeAsked') ?? false;
  Future<void> setNoticeAsked() => _write('noticeAsked', true);

  /// A backup has brought the settings to another phone: what was true of the
  /// old one only is dropped.
  Future<void> forgetPhone() async {
    for (final k in const ['noticeAsked', 'noticeHintClosed', 'notified', 'proxy']) {
      await _write(k, null);
    }
  }

  /// The first-run page has been seen.
  bool get welcomed => _prefs.getBool('welcomed') ?? false;
  set welcomed(bool v) => _set('welcomed', v);

  /// The day on which it was left, as 2026-12-22.
  String? get welcomedOn => _prefs.getString('welcomedOn');
  void leaveWelcome(String day) {
    unawaited(_write('welcomedOn', day));
    welcomed = true;
  }

  /// The id of the feed's notice the reader has closed.
  String? get closedNotice => _prefs.getString('closedNotice');
  set closedNotice(String? v) => _set('closedNotice', v);

  /// The key of the last edition a notification went out for.
  String? get notified => _prefs.getString('notified');
  Future<void> setNotified(String key) => _write('notified', key);

  /// The proxy of the network the phone was in when the app was last open, for
  /// the background check, which can't ask for it.
  String? get proxy => _prefs.getString('proxy');
  Future<void> setProxy(String? v) async {
    if (v != proxy) await _write('proxy', v);
  }

  /// What has been chosen since each [reload] under way asked for the file.
  final _meanwhile = <Map<String, Object?>>[];

  /// Reads the file again: the background check is another process image of
  /// the app, with its own copy. The answer may be older than what the reader
  /// has chosen by the time it comes; that stays.
  Future<void> reload() async {
    final newer = <String, Object?>{};
    _meanwhile.add(newer);
    try {
      await _prefs.reload();
    } finally {
      _meanwhile.remove(newer);
    }
    newer.forEach(_write);
    notifyListeners();
  }

  void _set(String key, Object? value) {
    unawaited(_write(key, value));
    notifyListeners();
  }

  /// Without a [value], the choice is taken back.
  Future<void> _write(String key, Object? value) {
    for (final newer in _meanwhile) {
      newer[key] = value;
    }
    return switch (value) {
      null => _prefs.remove(key),
      final bool v => _prefs.setBool(key, v),
      final int v => _prefs.setInt(key, v),
      final double v => _prefs.setDouble(key, v),
      _ => _prefs.setString(key, value as String),
    };
  }
}
