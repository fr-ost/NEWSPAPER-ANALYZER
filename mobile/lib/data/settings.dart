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
  set themeMode(ThemeMode v) => _set(() => _prefs.setString('theme', v.name));

  double get textSize {
    final v = _prefs.getDouble('textSize') ?? 1.0;
    return textSizes.contains(v) ? v : 1.0;
  }

  set textSize(double v) => _set(() => _prefs.setDouble('textSize', v));

  /// The morning notification. On from the start; it still needs the phone's
  /// permission.
  bool get dailyNotice => _prefs.getBool('dailyNotice') ?? true;
  set dailyNotice(bool v) => _set(() => _prefs.setBool('dailyNotice', v));

  /// The evening reminder, for a day whose quiz is still open.
  bool get eveningNotice => _prefs.getBool('eveningNotice') ?? false;
  set eveningNotice(bool v) => _set(() => _prefs.setBool('eveningNotice', v));

  /// The hours on offer for the evening reminder.
  static const eveningHours = [19, 20, 21, 22, 23];

  /// The hour in Dhaka at which the evening reminder comes.
  int get eveningHour {
    final v = _prefs.getInt('eveningHour') ?? 21;
    return eveningHours.contains(v) ? v : 21;
  }

  set eveningHour(int v) => _set(() => _prefs.setInt('eveningHour', v));

  /// The part for the written test is kept open on every story.
  bool get writtenOpen => _prefs.getBool('writtenOpen') ?? false;
  set writtenOpen(bool v) => _set(() => _prefs.setBool('writtenOpen', v));

  /// The hint above a quiz's options has done its work.
  bool get quizKnown => _prefs.getBool('quizKnown') ?? false;
  set quizKnown(bool v) => _set(() => _prefs.setBool('quizKnown', v));

  /// The line on the Today page about notifications being off was closed.
  bool get noticeHintClosed => _prefs.getBool('noticeHintClosed') ?? false;
  set noticeHintClosed(bool v) => _set(() => _prefs.setBool('noticeHintClosed', v));

  /// The phone's own question about notifications has been put on this phone.
  /// It is put once; after that only the phone's settings help.
  bool get noticeAsked => _prefs.getBool('noticeAsked') ?? false;
  Future<void> setNoticeAsked() => _prefs.setBool('noticeAsked', true);

  /// A backup has brought the settings to another phone: what was true of the
  /// old one only is dropped.
  Future<void> forgetPhone() async {
    for (final k in const ['noticeAsked', 'noticeHintClosed', 'notified', 'proxy']) {
      await _prefs.remove(k);
    }
  }

  /// The first-run page has been seen.
  bool get welcomed => _prefs.getBool('welcomed') ?? false;
  set welcomed(bool v) => _set(() => _prefs.setBool('welcomed', v));

  /// The day on which it was left, as 2026-12-22.
  String? get welcomedOn => _prefs.getString('welcomedOn');
  void leaveWelcome(String day) {
    _prefs.setString('welcomedOn', day);
    welcomed = true;
  }

  /// The id of the feed's notice the reader has closed.
  String? get closedNotice => _prefs.getString('closedNotice');
  set closedNotice(String? v) => _set(() => v == null ? _prefs.remove('closedNotice') : _prefs.setString('closedNotice', v));

  /// The key of the last edition a notification went out for.
  String? get notified => _prefs.getString('notified');
  Future<void> setNotified(String key) => _prefs.setString('notified', key);

  /// The proxy of the network the phone was in when the app was last open, for
  /// the background check, which can't ask for it.
  String? get proxy => _prefs.getString('proxy');
  Future<void> setProxy(String? v) async {
    if (v != proxy) await (v == null ? _prefs.remove('proxy') : _prefs.setString('proxy', v));
  }

  /// Reads the file again: the background check is another process image of
  /// the app, with its own copy.
  Future<void> reload() async {
    await _prefs.reload();
    notifyListeners();
  }

  void _set(Future<bool> Function() write) {
    write();
    notifyListeners();
  }
}
